-- Remaining schema: functions, triggers, views and policies
-- Safe/idempotent — run after `combined_schema_fixed.sql` completed.

-- 1) User-related functions and trigger
CREATE OR REPLACE FUNCTION public.email_for_username(_username text)
RETURNS text LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT email FROM public.profiles WHERE lower(username) = lower(_username) LIMIT 1
$$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_proc WHERE proname = 'email_for_username') THEN
    GRANT EXECUTE ON FUNCTION public.email_for_username(text) TO anon, authenticated;
  ELSE
    -- ensure grant
    GRANT EXECUTE ON FUNCTION public.email_for_username(text) TO anon, authenticated;
  END IF;
END $$;

CREATE OR REPLACE FUNCTION public.handle_new_user()
RETURNS TRIGGER LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE uc INT; req TEXT; uname TEXT;
BEGIN
  uname := NEW.raw_user_meta_data->>'username';
  INSERT INTO public.profiles (id, username, full_name, email)
    VALUES (NEW.id, uname, NEW.raw_user_meta_data->>'full_name', NEW.email)
    ON CONFLICT DO NOTHING;
  SELECT COUNT(*) INTO uc FROM auth.users;
  IF uc = 1 THEN
    INSERT INTO public.user_roles (user_id, role) VALUES (NEW.id, 'owner') ON CONFLICT DO NOTHING;
    RETURN NEW;
  END IF;
  req := NEW.raw_user_meta_data->>'requested_role';
  IF req IN ('intake_clerk','procurement_manager','production_operator','sales_executive','accounts') THEN
    INSERT INTO public.user_roles (user_id, role) VALUES (NEW.id, req::app_role) ON CONFLICT DO NOTHING;
  END IF;
  RETURN NEW;
END; $$;

-- create trigger on auth.users
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'on_auth_user_created') THEN
    DROP TRIGGER IF EXISTS on_auth_user_created ON auth.users;
    CREATE TRIGGER on_auth_user_created AFTER INSERT ON auth.users FOR EACH ROW EXECUTE FUNCTION public.handle_new_user();
  END IF;
END $$;

-- 2) Batch obligation trigger
CREATE OR REPLACE FUNCTION public.create_govt_obligation_for_batch()
RETURNS TRIGGER LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  IF NEW.owner_type = 'government' THEN
    INSERT INTO public.govt_obligations (agency_id, batch_id, paddy_received_qtl, rice_due_qtl)
    VALUES (NEW.govt_agency_id, NEW.id, NEW.net_quantity_qtl, ROUND(NEW.net_quantity_qtl * 0.67, 3));
  END IF;
  RETURN NEW;
END; $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'trg_batch_oblig') THEN
    DROP TRIGGER IF EXISTS trg_batch_oblig ON public.paddy_batches;
    CREATE TRIGGER trg_batch_oblig AFTER INSERT ON public.paddy_batches FOR EACH ROW EXECUTE FUNCTION public.create_govt_obligation_for_batch();
  END IF;
END $$;

-- 3) Procurement and inventory triggers (create or replace functions, recreate triggers)
CREATE OR REPLACE FUNCTION public.proc_outstanding()
RETURNS TRIGGER LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  IF NEW.payment_mode = 'credit' THEN
    UPDATE public.suppliers SET outstanding = outstanding + NEW.total_amount WHERE id = NEW.supplier_id;
  END IF;
  RETURN NEW;
END; $$;
DO $$ BEGIN
  DROP TRIGGER IF EXISTS trg_pr_out ON public.procurements;
  CREATE TRIGGER trg_pr_out AFTER INSERT ON public.procurements FOR EACH ROW EXECUTE FUNCTION public.proc_outstanding();
END $$;

CREATE OR REPLACE FUNCTION public.batch_add_inv()
RETURNS TRIGGER LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  IF NEW.storage_choice <> 'direct_production' THEN
    UPDATE public.inventory SET quantity_qtl = quantity_qtl + NEW.net_quantity_qtl, updated_at = now() WHERE product = 'paddy';
  END IF;
  RETURN NEW;
END; $$;
DO $$ BEGIN
  DROP TRIGGER IF EXISTS trg_batch_inv ON public.paddy_batches;
  CREATE TRIGGER trg_batch_inv AFTER INSERT ON public.paddy_batches FOR EACH ROW EXECUTE FUNCTION public.batch_add_inv();
END $$;

CREATE OR REPLACE FUNCTION public.prod_apply()
RETURNS TRIGGER LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE b RECORD;
BEGIN
  SELECT * INTO b FROM public.paddy_batches WHERE id = NEW.batch_id FOR UPDATE;
  IF NEW.paddy_used_qtl > b.remaining_qtl THEN
    RAISE EXCEPTION 'Used quantity (%) exceeds batch remaining (%)', NEW.paddy_used_qtl, b.remaining_qtl;
  END IF;
  UPDATE public.paddy_batches
    SET remaining_qtl = remaining_qtl - NEW.paddy_used_qtl,
        status = CASE WHEN remaining_qtl - NEW.paddy_used_qtl <= 0 THEN 'consumed'::batch_status ELSE 'in_production'::batch_status END
    WHERE id = NEW.batch_id;
  IF b.storage_choice <> 'direct_production' THEN
    UPDATE public.inventory SET quantity_qtl = quantity_qtl - NEW.paddy_used_qtl, updated_at = now() WHERE product = 'paddy';
  END IF;
  UPDATE public.inventory SET quantity_qtl = quantity_qtl + NEW.rice_qtl, updated_at = now() WHERE product = 'rice';
  UPDATE public.inventory SET quantity_qtl = quantity_qtl + NEW.bran_qtl, updated_at = now() WHERE product = 'bran';
  UPDATE public.inventory SET quantity_qtl = quantity_qtl + NEW.broken_rice_qtl, updated_at = now() WHERE product = 'broken_rice';
  UPDATE public.inventory SET quantity_qtl = quantity_qtl + NEW.husk_qtl, updated_at = now() WHERE product = 'husk';
  RETURN NEW;
END; $$;
DO $$ BEGIN
  DROP TRIGGER IF EXISTS trg_prod_apply ON public.production_runs;
  CREATE TRIGGER trg_prod_apply AFTER INSERT ON public.production_runs FOR EACH ROW EXECUTE FUNCTION public.prod_apply();
END $$;

CREATE OR REPLACE FUNCTION public.prod_update_apply()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  IF NEW.rice_qtl <> OLD.rice_qtl THEN
    UPDATE public.inventory SET quantity_qtl = quantity_qtl + (NEW.rice_qtl - OLD.rice_qtl), updated_at = now() WHERE product = 'rice';
  END IF;
  IF NEW.bran_qtl <> OLD.bran_qtl THEN
    UPDATE public.inventory SET quantity_qtl = quantity_qtl + (NEW.bran_qtl - OLD.bran_qtl), updated_at = now() WHERE product = 'bran';
  END IF;
  IF NEW.broken_rice_qtl <> OLD.broken_rice_qtl THEN
    UPDATE public.inventory SET quantity_qtl = quantity_qtl + (NEW.broken_rice_qtl - OLD.broken_rice_qtl), updated_at = now() WHERE product = 'broken_rice';
  END IF;
  IF NEW.husk_qtl <> OLD.husk_qtl THEN
    UPDATE public.inventory SET quantity_qtl = quantity_qtl + (NEW.husk_qtl - OLD.husk_qtl), updated_at = now() WHERE product = 'husk';
  END IF;
  IF (NEW.rice_qtl + NEW.bran_qtl + NEW.broken_rice_qtl + NEW.husk_qtl) > 0
     AND (OLD.rice_qtl + OLD.bran_qtl + OLD.broken_rice_qtl + OLD.husk_qtl) = 0 THEN
    UPDATE public.paddy_batches SET status = 'consumed', updated_at = now()
      WHERE id = NEW.batch_id AND status = 'in_production';
  END IF;
  RETURN NEW;
END $$;
DO $$ BEGIN
  DROP TRIGGER IF EXISTS prod_update_apply_t ON public.production_runs;
  CREATE TRIGGER prod_update_apply_t AFTER UPDATE ON public.production_runs FOR EACH ROW EXECUTE FUNCTION public.prod_update_apply();
END $$;

-- 4) Sales/collections/supplier_payments triggers and functions
CREATE OR REPLACE FUNCTION public.sales_apply()
RETURNS TRIGGER LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE iq NUMERIC;
BEGIN
  SELECT quantity_qtl INTO iq FROM public.inventory WHERE product = NEW.product FOR UPDATE;
  IF NEW.quantity_qtl > iq THEN
    RAISE EXCEPTION 'Insufficient % stock: have %, need %', NEW.product, iq, NEW.quantity_qtl;
  END IF;
  UPDATE public.inventory SET quantity_qtl = quantity_qtl - NEW.quantity_qtl, updated_at = now() WHERE product = NEW.product;
  IF NEW.dispatch_type = 'sale' AND NEW.customer_id IS NOT NULL THEN
    UPDATE public.customers SET outstanding = outstanding + NEW.total_amount WHERE id = NEW.customer_id;
  ELSIF NEW.dispatch_type = 'government_return' AND NEW.agency_id IS NOT NULL AND NEW.product = 'rice' THEN
    UPDATE public.govt_obligations SET rice_returned_qtl = rice_returned_qtl + NEW.quantity_qtl
      WHERE id = (SELECT id FROM public.govt_obligations WHERE agency_id = NEW.agency_id AND (rice_due_qtl - rice_returned_qtl) > 0 ORDER BY created_at LIMIT 1);
  END IF;
  RETURN NEW;
END; $$;
DO $$ BEGIN
  DROP TRIGGER IF EXISTS trg_sales_apply ON public.sales;
  CREATE TRIGGER trg_sales_apply AFTER INSERT ON public.sales FOR EACH ROW EXECUTE FUNCTION public.sales_apply();
END $$;

CREATE OR REPLACE FUNCTION public.coll_apply()
RETURNS TRIGGER LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN UPDATE public.customers SET outstanding = outstanding - NEW.amount WHERE id = NEW.customer_id; RETURN NEW; END; $$;
DO $$ BEGIN
  DROP TRIGGER IF EXISTS trg_coll ON public.collections;
  CREATE TRIGGER trg_coll AFTER INSERT ON public.collections FOR EACH ROW EXECUTE FUNCTION public.coll_apply();
END $$;

CREATE OR REPLACE FUNCTION public.sp_apply()
RETURNS TRIGGER LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN UPDATE public.suppliers SET outstanding = outstanding - NEW.amount WHERE id = NEW.supplier_id; RETURN NEW; END; $$;
DO $$ BEGIN
  DROP TRIGGER IF EXISTS trg_sp ON public.supplier_payments;
  CREATE TRIGGER trg_sp AFTER INSERT ON public.supplier_payments FOR EACH ROW EXECUTE FUNCTION public.sp_apply();
END $$;

-- 5) Batch audit functions and triggers
CREATE OR REPLACE FUNCTION public.write_batch_audit(
  _batch_id uuid, _action text, _entity text, _summary text, _details jsonb
) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE uid uuid := auth.uid(); em text; rs text;
BEGIN
  SELECT email INTO em FROM public.profiles WHERE id = uid;
  SELECT string_agg(role::text, ',') INTO rs FROM public.user_roles WHERE user_id = uid;
  INSERT INTO public.batch_audit_log(batch_id, actor_id, actor_email, actor_roles, action, entity, summary, details)
  VALUES (_batch_id, uid, em, rs, _action, _entity, _summary, _details);
END $$;

CREATE OR REPLACE FUNCTION public.tr_audit_batch() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  IF TG_OP = 'INSERT' THEN
    PERFORM public.write_batch_audit(NEW.id, 'created', 'batch',
      'Batch '||NEW.batch_number||' created · '||NEW.net_quantity_qtl||' qtl '||NEW.owner_type, to_jsonb(NEW));
  ELSIF TG_OP = 'UPDATE' THEN
    PERFORM public.write_batch_audit(NEW.id, 'updated', 'batch',
      'Batch updated (status '||OLD.status||' → '||NEW.status||', remaining '||OLD.remaining_qtl||' → '||NEW.remaining_qtl||')',
      jsonb_build_object('old', to_jsonb(OLD), 'new', to_jsonb(NEW)));
  ELSIF TG_OP = 'DELETE' THEN
    PERFORM public.write_batch_audit(OLD.id, 'deleted', 'batch', 'Batch '||OLD.batch_number||' deleted', to_jsonb(OLD));
    RETURN OLD;
  END IF;
  RETURN NEW;
END $$;
DO $$ BEGIN
  DROP TRIGGER IF EXISTS batch_audit_ins ON public.paddy_batches;
  DROP TRIGGER IF EXISTS batch_audit_upd ON public.paddy_batches;
  DROP TRIGGER IF EXISTS batch_audit_del ON public.paddy_batches;
  CREATE TRIGGER batch_audit_ins AFTER INSERT ON public.paddy_batches FOR EACH ROW EXECUTE FUNCTION public.tr_audit_batch();
  CREATE TRIGGER batch_audit_upd AFTER UPDATE ON public.paddy_batches FOR EACH ROW EXECUTE FUNCTION public.tr_audit_batch();
  CREATE TRIGGER batch_audit_del AFTER DELETE ON public.paddy_batches FOR EACH ROW EXECUTE FUNCTION public.tr_audit_batch();
END $$;

CREATE OR REPLACE FUNCTION public.tr_audit_intake() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  PERFORM public.write_batch_audit(NEW.batch_id, 'intake_recorded', 'intake',
    'Truck '||COALESCE(NEW.truck_number,'—')||' · gross '||NEW.gross_weight_qtl||' qtl · net '||NEW.net_quantity_qtl||' qtl',
    to_jsonb(NEW));
  RETURN NEW;
END $$;
DO $$ BEGIN
  DROP TRIGGER IF EXISTS batch_audit_intake ON public.paddy_intakes;
  CREATE TRIGGER batch_audit_intake AFTER INSERT ON public.paddy_intakes FOR EACH ROW EXECUTE FUNCTION public.tr_audit_intake();
END $$;

CREATE OR REPLACE FUNCTION public.tr_audit_proc() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE sname text;
BEGIN
  SELECT name INTO sname FROM public.suppliers WHERE id = NEW.supplier_id;
  PERFORM public.write_batch_audit(NEW.batch_id, 'procurement_linked', 'procurement',
    'Linked to supplier '||COALESCE(sname,'—')||' · rate ₹'||NEW.purchase_rate||'/qtl · '||NEW.payment_mode,
    to_jsonb(NEW));
  RETURN NEW;
END $$;
DO $$ BEGIN
  DROP TRIGGER IF EXISTS batch_audit_proc ON public.procurements;
  CREATE TRIGGER batch_audit_proc AFTER INSERT ON public.procurements FOR EACH ROW EXECUTE FUNCTION public.tr_audit_proc();
END $$;

CREATE OR REPLACE FUNCTION public.tr_audit_prod() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  PERFORM public.write_batch_audit(NEW.batch_id, 'production_run', 'production_run',
    'Milled '||NEW.paddy_used_qtl||' qtl → rice '||NEW.rice_qtl||' qtl ('||COALESCE(round(NEW.recovery_pct::numeric,1)::text,'—')||'% recovery)',
    to_jsonb(NEW));
  RETURN NEW;
END $$;
DO $$ BEGIN
  DROP TRIGGER IF EXISTS batch_audit_prod ON public.production_runs;
  CREATE TRIGGER batch_audit_prod AFTER INSERT ON public.production_runs FOR EACH ROW EXECUTE FUNCTION public.tr_audit_prod();
END $$;

CREATE OR REPLACE FUNCTION public.tr_audit_prod_update()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  IF (NEW.rice_qtl + NEW.bran_qtl + NEW.broken_rice_qtl + NEW.husk_qtl) >
     (OLD.rice_qtl + OLD.bran_qtl + OLD.broken_rice_qtl + OLD.husk_qtl) THEN
    PERFORM public.write_batch_audit(NEW.batch_id, 'output_recorded', 'production_run',
      'Output recorded · rice '||NEW.rice_qtl||' qtl · bran '||NEW.bran_qtl||' qtl · broken '||NEW.broken_rice_qtl||' qtl · husk '||NEW.husk_qtl||
        ' qtl ('||COALESCE(round(NEW.recovery_pct::numeric,1)::text,'—')||'% recovery)',
      jsonb_build_object('old', to_jsonb(OLD), 'new', to_jsonb(NEW)));
  END IF;
  RETURN NEW;
END $$;
DO $$ BEGIN
  DROP TRIGGER IF EXISTS tr_audit_prod_update ON public.production_runs;
  CREATE TRIGGER tr_audit_prod_update AFTER UPDATE ON public.production_runs FOR EACH ROW EXECUTE FUNCTION public.tr_audit_prod_update();
END $$;

-- 6) Views
CREATE OR REPLACE VIEW public.batch_payables WITH (security_invoker=on) AS
SELECT b.id AS batch_id, b.batch_number, b.owner_name, b.owner_type, b.variety, b.net_quantity_qtl,
       b.created_at AS batch_date,
       pr.supplier_id, s.name AS supplier_name,
       pr.purchase_rate, pr.total_amount, pr.payment_mode, pr.due_date, pr.created_at AS procurement_date,
       COALESCE(p.paid, 0) AS paid_amount,
       CASE WHEN pr.id IS NULL THEN NULL::numeric ELSE pr.total_amount - COALESCE(p.paid, 0) END AS outstanding,
       (pr.id IS NULL) AS procurement_pending
  FROM public.paddy_batches b
  LEFT JOIN public.procurements pr ON pr.batch_id = b.id
  LEFT JOIN public.suppliers s ON s.id = pr.supplier_id
  LEFT JOIN (SELECT batch_id, sum(amount) AS paid FROM public.supplier_payments WHERE batch_id IS NOT NULL GROUP BY batch_id) p ON p.batch_id = b.id
 WHERE b.owner_type = 'private'::public.owner_type;

CREATE OR REPLACE VIEW public.batch_receivables WITH (security_invoker=on) AS
SELECT b.id AS batch_id, b.batch_number, b.owner_name, b.variety,
       sl.customer_id, c.name AS customer_name,
       COALESCE(SUM(sl.total_amount),0) AS sold_amount,
       COALESCE(MAX(col.collected),0) AS collected_amount,
       CASE WHEN count(sl.id) = 0 THEN NULL::numeric ELSE COALESCE(SUM(sl.total_amount),0) - COALESCE(MAX(col.collected),0) END AS outstanding,
       MAX(sl.sale_date) AS last_sale_date,
       (count(sl.id) = 0) AS sale_pending
  FROM public.paddy_batches b
  LEFT JOIN public.sales sl ON sl.batch_id = b.id AND sl.dispatch_type = 'sale'::public.dispatch_type AND sl.customer_id IS NOT NULL
  LEFT JOIN public.customers c ON c.id = sl.customer_id
  LEFT JOIN (SELECT batch_id, customer_id, sum(amount) AS collected FROM public.collections WHERE batch_id IS NOT NULL GROUP BY batch_id, customer_id) col
         ON col.batch_id = b.id AND col.customer_id = sl.customer_id
 GROUP BY b.id, b.batch_number, b.owner_name, b.variety, sl.customer_id, c.name;

GRANT SELECT ON public.batch_payables TO authenticated;
GRANT SELECT ON public.batch_receivables TO authenticated;
GRANT ALL ON public.batch_payables TO service_role;
GRANT ALL ON public.batch_receivables TO service_role;

-- 7) Policies that are safe to add now
DO $$
DECLARE p text;
  pols text[] := ARRAY['p_sel','p_upd','p_ins','ur_sel','ur_mgr','ms_read_all','ms_write_owner'];
BEGIN
  -- profiles policies
  IF NOT EXISTS (SELECT 1 FROM pg_policy WHERE polname='p_sel' AND polrelid='public.profiles'::regclass) THEN
    CREATE POLICY p_sel ON public.profiles FOR SELECT TO authenticated USING (true);
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_policy WHERE polname='p_upd' AND polrelid='public.profiles'::regclass) THEN
    CREATE POLICY p_upd ON public.profiles FOR UPDATE TO authenticated USING (auth.uid() = id);
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_policy WHERE polname='p_ins' AND polrelid='public.profiles'::regclass) THEN
    CREATE POLICY p_ins ON public.profiles FOR INSERT TO authenticated WITH CHECK (auth.uid() = id);
  END IF;
  -- user_roles policies
  IF NOT EXISTS (SELECT 1 FROM pg_policy WHERE polname='ur_sel' AND polrelid='public.user_roles'::regclass) THEN
    CREATE POLICY ur_sel ON public.user_roles FOR SELECT TO authenticated USING (true);
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_policy WHERE polname='ur_mgr' AND polrelid='public.user_roles'::regclass) THEN
    CREATE POLICY ur_mgr ON public.user_roles FOR ALL TO authenticated USING (public.is_owner(auth.uid())) WITH CHECK (public.is_owner(auth.uid()));
  END IF;
  -- mill settings policies
  IF NOT EXISTS (SELECT 1 FROM pg_policy WHERE polname='ms_read_all' AND polrelid='public.mill_settings'::regclass) THEN
    CREATE POLICY ms_read_all ON public.mill_settings FOR SELECT TO authenticated USING (true);
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_policy WHERE polname='ms_write_owner' AND polrelid='public.mill_settings'::regclass) THEN
    CREATE POLICY ms_write_owner ON public.mill_settings FOR UPDATE TO authenticated USING (public.is_owner(auth.uid())) WITH CHECK (public.is_owner(auth.uid()));
  END IF;
END $$;

-- 8) Storage bucket policies (if storage schema exists)
DO $$ BEGIN
  IF to_regclass('storage.objects') IS NOT NULL THEN
    IF NOT EXISTS (SELECT 1 FROM pg_policy WHERE polrelid='storage.objects'::regclass AND polname='godown_photos_auth_read') THEN
      CREATE POLICY godown_photos_auth_read ON storage.objects FOR SELECT TO authenticated USING (bucket_id = 'godown-photos');
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_policy WHERE polrelid='storage.objects'::regclass AND polname='godown_photos_auth_insert') THEN
      CREATE POLICY godown_photos_auth_insert ON storage.objects FOR INSERT TO authenticated WITH CHECK (bucket_id = 'godown-photos');
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_policy WHERE polrelid='storage.objects'::regclass AND polname='godown_photos_auth_update') THEN
      CREATE POLICY godown_photos_auth_update ON storage.objects FOR UPDATE TO authenticated USING (bucket_id = 'godown-photos');
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_policy WHERE polrelid='storage.objects'::regclass AND polname='godown_photos_auth_delete') THEN
      CREATE POLICY godown_photos_auth_delete ON storage.objects FOR DELETE TO authenticated USING (bucket_id = 'godown-photos');
    END IF;
  END IF;
END $$;

-- Done. Run this file in Supabase SQL Editor.
