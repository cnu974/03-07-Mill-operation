-- See attached SQL
CREATE TYPE public.app_role AS ENUM ('owner','intake_clerk','procurement_manager','production_operator','sales_executive','accounts');

CREATE TABLE public.profiles (
  id UUID PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
  username TEXT UNIQUE,
  full_name TEXT, email TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
GRANT SELECT, INSERT, UPDATE ON public.profiles TO authenticated;
GRANT ALL ON public.profiles TO service_role;
ALTER TABLE public.profiles ENABLE ROW LEVEL SECURITY;
CREATE POLICY "p_sel" ON public.profiles FOR SELECT TO authenticated USING (true);
CREATE POLICY "p_upd" ON public.profiles FOR UPDATE TO authenticated USING (auth.uid() = id);
CREATE POLICY "p_ins" ON public.profiles FOR INSERT TO authenticated WITH CHECK (auth.uid() = id);

CREATE TABLE public.user_roles (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  role app_role NOT NULL,
  UNIQUE (user_id, role)
);
GRANT SELECT ON public.user_roles TO authenticated;
GRANT ALL ON public.user_roles TO service_role;
ALTER TABLE public.user_roles ENABLE ROW LEVEL SECURITY;

CREATE OR REPLACE FUNCTION public.has_role(_user_id uuid, _role app_role)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT EXISTS (SELECT 1 FROM public.user_roles WHERE user_id = _user_id AND role = _role)
$$;
CREATE OR REPLACE FUNCTION public.is_owner(_user_id uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT EXISTS (SELECT 1 FROM public.user_roles WHERE user_id = _user_id AND role = 'owner')
$$;

CREATE POLICY "ur_sel" ON public.user_roles FOR SELECT TO authenticated USING (true);
CREATE POLICY "ur_mgr" ON public.user_roles FOR ALL TO authenticated USING (public.is_owner(auth.uid())) WITH CHECK (public.is_owner(auth.uid()));

CREATE OR REPLACE FUNCTION public.email_for_username(_username text)
RETURNS text LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT email FROM public.profiles WHERE lower(username) = lower(_username) LIMIT 1
$$;
GRANT EXECUTE ON FUNCTION public.email_for_username(text) TO anon, authenticated;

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
CREATE TRIGGER on_auth_user_created AFTER INSERT ON auth.users FOR EACH ROW EXECUTE FUNCTION public.handle_new_user();

CREATE OR REPLACE FUNCTION public.touch_updated_at()
RETURNS TRIGGER LANGUAGE plpgsql AS $$ BEGIN NEW.updated_at = now(); RETURN NEW; END; $$;
CREATE TABLE public.suppliers (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  name TEXT NOT NULL, phone TEXT, address TEXT, gstin TEXT,
  outstanding NUMERIC(14,2) NOT NULL DEFAULT 0,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(), updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
GRANT SELECT, INSERT, UPDATE, DELETE ON public.suppliers TO authenticated;
GRANT ALL ON public.suppliers TO service_role;
ALTER TABLE public.suppliers ENABLE ROW LEVEL SECURITY;
CREATE TRIGGER trg_s_u BEFORE UPDATE ON public.suppliers FOR EACH ROW EXECUTE FUNCTION public.touch_updated_at();

CREATE TABLE public.customers (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  name TEXT NOT NULL, phone TEXT, address TEXT, gstin TEXT,
  outstanding NUMERIC(14,2) NOT NULL DEFAULT 0,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(), updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
GRANT SELECT, INSERT, UPDATE, DELETE ON public.customers TO authenticated;
GRANT ALL ON public.customers TO service_role;
ALTER TABLE public.customers ENABLE ROW LEVEL SECURITY;
CREATE TRIGGER trg_c_u BEFORE UPDATE ON public.customers FOR EACH ROW EXECUTE FUNCTION public.touch_updated_at();

CREATE TABLE public.govt_agencies (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  name TEXT NOT NULL, contact TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
GRANT SELECT, INSERT, UPDATE, DELETE ON public.govt_agencies TO authenticated;
GRANT ALL ON public.govt_agencies TO service_role;
ALTER TABLE public.govt_agencies ENABLE ROW LEVEL SECURITY;

CREATE TYPE public.owner_type AS ENUM ('government','private');
CREATE TYPE public.batch_status AS ENUM ('available','drying','in_production','consumed');
CREATE TYPE public.storage_choice AS ENUM ('stored','drying','direct_production');

CREATE SEQUENCE public.batch_seq START 1;

CREATE TABLE public.paddy_batches (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  batch_number TEXT NOT NULL UNIQUE,
  owner_type owner_type NOT NULL,
  owner_name TEXT NOT NULL,
  govt_agency_id UUID REFERENCES public.govt_agencies(id),
  variety TEXT,
  net_quantity_qtl NUMERIC(12,3) NOT NULL,
  remaining_qtl NUMERIC(12,3) NOT NULL,
  moisture_pct NUMERIC(5,2),
  storage_choice storage_choice NOT NULL,
  location TEXT,
  status batch_status NOT NULL DEFAULT 'available',
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
GRANT SELECT, INSERT, UPDATE, DELETE ON public.paddy_batches TO authenticated;
GRANT ALL ON public.paddy_batches TO service_role;
ALTER TABLE public.paddy_batches ENABLE ROW LEVEL SECURITY;
CREATE TRIGGER trg_b_u BEFORE UPDATE ON public.paddy_batches FOR EACH ROW EXECUTE FUNCTION public.touch_updated_at();

CREATE OR REPLACE FUNCTION public.next_batch_number()
RETURNS TEXT LANGUAGE sql SET search_path = public AS $$
  SELECT 'PB-' || to_char(now(),'YYYY') || '-' || lpad(nextval('public.batch_seq')::text, 4, '0')
$$;

CREATE TABLE public.paddy_intakes (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  batch_id UUID NOT NULL REFERENCES public.paddy_batches(id) ON DELETE CASCADE,
  intake_date DATE NOT NULL DEFAULT CURRENT_DATE,
  truck_number TEXT,
  gross_weight_qtl NUMERIC(12,3) NOT NULL,
  tare_weight_qtl NUMERIC(12,3) NOT NULL DEFAULT 0,
  deduction_qtl NUMERIC(12,3) NOT NULL DEFAULT 0,
  net_quantity_qtl NUMERIC(12,3) NOT NULL,
  moisture_pct NUMERIC(5,2),
  remarks TEXT,
  photo_urls TEXT[] DEFAULT '{}',
  created_by UUID REFERENCES auth.users(id),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
GRANT SELECT, INSERT, UPDATE, DELETE ON public.paddy_intakes TO authenticated;
GRANT ALL ON public.paddy_intakes TO service_role;
ALTER TABLE public.paddy_intakes ENABLE ROW LEVEL SECURITY;

CREATE TABLE public.govt_obligations (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  agency_id UUID REFERENCES public.govt_agencies(id),
  batch_id UUID REFERENCES public.paddy_batches(id),
  paddy_received_qtl NUMERIC(12,3) NOT NULL,
  rice_due_qtl NUMERIC(12,3) NOT NULL,
  rice_returned_qtl NUMERIC(12,3) NOT NULL DEFAULT 0,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
GRANT SELECT, INSERT, UPDATE, DELETE ON public.govt_obligations TO authenticated;
GRANT ALL ON public.govt_obligations TO service_role;
ALTER TABLE public.govt_obligations ENABLE ROW LEVEL SECURITY;

CREATE OR REPLACE FUNCTION public.create_govt_obligation_for_batch()
RETURNS TRIGGER LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  IF NEW.owner_type = 'government' THEN
    INSERT INTO public.govt_obligations (agency_id, batch_id, paddy_received_qtl, rice_due_qtl)
    VALUES (NEW.govt_agency_id, NEW.id, NEW.net_quantity_qtl, ROUND(NEW.net_quantity_qtl * 0.67, 3));
  END IF;
  RETURN NEW;
END; $$;
CREATE TRIGGER trg_batch_oblig AFTER INSERT ON public.paddy_batches FOR EACH ROW EXECUTE FUNCTION public.create_govt_obligation_for_batch();

CREATE TYPE public.payment_mode AS ENUM ('cash','bank','upi','cheque','credit');

CREATE TABLE public.procurements (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  batch_id UUID NOT NULL REFERENCES public.paddy_batches(id) ON DELETE CASCADE,
  supplier_id UUID NOT NULL REFERENCES public.suppliers(id),
  purchase_rate NUMERIC(12,2) NOT NULL,
  total_amount NUMERIC(14,2) NOT NULL,
  payment_mode payment_mode NOT NULL,
  due_date DATE,
  notes TEXT,
  created_by UUID REFERENCES auth.users(id),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
GRANT SELECT, INSERT, UPDATE, DELETE ON public.procurements TO authenticated;
GRANT ALL ON public.procurements TO service_role;
ALTER TABLE public.procurements ENABLE ROW LEVEL SECURITY;

CREATE OR REPLACE FUNCTION public.proc_outstanding()
RETURNS TRIGGER LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  IF NEW.payment_mode = 'credit' THEN
    UPDATE public.suppliers SET outstanding = outstanding + NEW.total_amount WHERE id = NEW.supplier_id;
  END IF;
  RETURN NEW;
END; $$;
CREATE TRIGGER trg_pr_out AFTER INSERT ON public.procurements FOR EACH ROW EXECUTE FUNCTION public.proc_outstanding();

CREATE TYPE public.product_type AS ENUM ('paddy','rice','bran','broken_rice','husk');

CREATE TABLE public.inventory (
  product product_type PRIMARY KEY,
  quantity_qtl NUMERIC(14,3) NOT NULL DEFAULT 0,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
GRANT SELECT ON public.inventory TO authenticated;
GRANT ALL ON public.inventory TO service_role;
ALTER TABLE public.inventory ENABLE ROW LEVEL SECURITY;
INSERT INTO public.inventory (product) VALUES ('paddy'),('rice'),('bran'),('broken_rice'),('husk');

CREATE OR REPLACE FUNCTION public.batch_add_inv()
RETURNS TRIGGER LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  IF NEW.storage_choice <> 'direct_production' THEN
    UPDATE public.inventory SET quantity_qtl = quantity_qtl + NEW.net_quantity_qtl, updated_at = now() WHERE product = 'paddy';
  END IF;
  RETURN NEW;
END; $$;
CREATE TRIGGER trg_batch_inv AFTER INSERT ON public.paddy_batches FOR EACH ROW EXECUTE FUNCTION public.batch_add_inv();

CREATE OR REPLACE FUNCTION public.batch_update_inv()
RETURNS TRIGGER LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  IF NEW.storage_choice <> 'direct_production' THEN
    UPDATE public.inventory
      SET quantity_qtl = quantity_qtl + (NEW.net_quantity_qtl - COALESCE(OLD.net_quantity_qtl, 0)),
          updated_at = now()
      WHERE product = 'paddy';
  ELSE
    IF OLD.storage_choice IS NOT NULL AND OLD.storage_choice <> 'direct_production' THEN
      UPDATE public.inventory
        SET quantity_qtl = quantity_qtl - COALESCE(OLD.net_quantity_qtl, 0),
            updated_at = now()
        WHERE product = 'paddy';
    END IF;
  END IF;
  RETURN NEW;
END; $$;
CREATE TRIGGER trg_batch_upd AFTER UPDATE ON public.paddy_batches FOR EACH ROW EXECUTE FUNCTION public.batch_update_inv();

CREATE TABLE public.production_runs (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  run_date DATE NOT NULL DEFAULT CURRENT_DATE,
  batch_id UUID NOT NULL REFERENCES public.paddy_batches(id),
  paddy_used_qtl NUMERIC(12,3) NOT NULL,
  rice_qtl NUMERIC(12,3) NOT NULL DEFAULT 0,
  bran_qtl NUMERIC(12,3) NOT NULL DEFAULT 0,
  broken_rice_qtl NUMERIC(12,3) NOT NULL DEFAULT 0,
  husk_qtl NUMERIC(12,3) NOT NULL DEFAULT 0,
  recovery_pct NUMERIC(6,2) GENERATED ALWAYS AS (
    CASE WHEN paddy_used_qtl > 0 THEN ROUND((rice_qtl / paddy_used_qtl)*100, 2) ELSE 0 END
  ) STORED,
  notes TEXT,
  created_by UUID REFERENCES auth.users(id),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
GRANT SELECT, INSERT, UPDATE, DELETE ON public.production_runs TO authenticated;
GRANT ALL ON public.production_runs TO service_role;
ALTER TABLE public.production_runs ENABLE ROW LEVEL SECURITY;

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
CREATE TRIGGER trg_prod_apply AFTER INSERT ON public.production_runs FOR EACH ROW EXECUTE FUNCTION public.prod_apply();

CREATE TYPE public.dispatch_type AS ENUM ('sale','government_return');

CREATE TABLE public.sales (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  sale_date DATE NOT NULL DEFAULT CURRENT_DATE,
  dispatch_type dispatch_type NOT NULL,
  customer_id UUID REFERENCES public.customers(id),
  agency_id UUID REFERENCES public.govt_agencies(id),
  product product_type NOT NULL,
  quantity_qtl NUMERIC(12,3) NOT NULL,
  rate NUMERIC(12,2) NOT NULL DEFAULT 0,
  total_amount NUMERIC(14,2) NOT NULL DEFAULT 0,
  truck_number TEXT,
  notes TEXT,
  created_by UUID REFERENCES auth.users(id),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
GRANT SELECT, INSERT, UPDATE, DELETE ON public.sales TO authenticated;
GRANT ALL ON public.sales TO service_role;
ALTER TABLE public.sales ENABLE ROW LEVEL SECURITY;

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
CREATE TRIGGER trg_sales_apply AFTER INSERT ON public.sales FOR EACH ROW EXECUTE FUNCTION public.sales_apply();

CREATE TABLE public.collections (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  customer_id UUID NOT NULL REFERENCES public.customers(id),
  receipt_date DATE NOT NULL DEFAULT CURRENT_DATE,
  amount NUMERIC(14,2) NOT NULL,
  payment_mode payment_mode NOT NULL,
  reference TEXT,
  created_by UUID REFERENCES auth.users(id),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
GRANT SELECT, INSERT, UPDATE, DELETE ON public.collections TO authenticated;
GRANT ALL ON public.collections TO service_role;
ALTER TABLE public.collections ENABLE ROW LEVEL SECURITY;

CREATE OR REPLACE FUNCTION public.coll_apply()
RETURNS TRIGGER LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN UPDATE public.customers SET outstanding = outstanding - NEW.amount WHERE id = NEW.customer_id; RETURN NEW; END; $$;
CREATE TRIGGER trg_coll AFTER INSERT ON public.collections FOR EACH ROW EXECUTE FUNCTION public.coll_apply();

CREATE TABLE public.supplier_payments (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  supplier_id UUID NOT NULL REFERENCES public.suppliers(id),
  payment_date DATE NOT NULL DEFAULT CURRENT_DATE,
  amount NUMERIC(14,2) NOT NULL,
  payment_mode payment_mode NOT NULL,
  reference TEXT,
  created_by UUID REFERENCES auth.users(id),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
GRANT SELECT, INSERT, UPDATE, DELETE ON public.supplier_payments TO authenticated;
GRANT ALL ON public.supplier_payments TO service_role;
ALTER TABLE public.supplier_payments ENABLE ROW LEVEL SECURITY;

CREATE OR REPLACE FUNCTION public.sp_apply()
RETURNS TRIGGER LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN UPDATE public.suppliers SET outstanding = outstanding - NEW.amount WHERE id = NEW.supplier_id; RETURN NEW; END; $$;
CREATE TRIGGER trg_sp AFTER INSERT ON public.supplier_payments FOR EACH ROW EXECUTE FUNCTION public.sp_apply();

CREATE TYPE public.expense_category AS ENUM ('labour','diesel','electricity','repairs','transport','packing','miscellaneous');

CREATE TABLE public.expenses (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  expense_date DATE NOT NULL DEFAULT CURRENT_DATE,
  category expense_category NOT NULL,
  amount NUMERIC(14,2) NOT NULL,
  payment_mode payment_mode NOT NULL,
  notes TEXT,
  created_by UUID REFERENCES auth.users(id),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
GRANT SELECT, INSERT, UPDATE, DELETE ON public.expenses TO authenticated;
GRANT ALL ON public.expenses TO service_role;
ALTER TABLE public.expenses ENABLE ROW LEVEL SECURITY;

CREATE OR REPLACE VIEW public.cash_movements WITH (security_invoker=on) AS
  SELECT receipt_date AS dt, 'in'::text AS direction, amount, payment_mode, 'Collection'::text AS source FROM public.collections
  UNION ALL
  SELECT payment_date, 'out', amount, payment_mode, 'Supplier Payment' FROM public.supplier_payments
  UNION ALL
  SELECT expense_date, 'out', amount, payment_mode, 'Expense' FROM public.expenses
  UNION ALL
  SELECT created_at::date, 'out', total_amount, payment_mode, 'Procurement' FROM public.procurements WHERE payment_mode <> 'credit';
GRANT SELECT ON public.cash_movements TO authenticated;

CREATE TABLE public.batch_audit_log (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  batch_id uuid REFERENCES public.paddy_batches(id) ON DELETE CASCADE,
  actor_id uuid,
  actor_email text,
  actor_roles text,
  action text NOT NULL,
  entity text NOT NULL,
  summary text,
  details jsonb,
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX batch_audit_log_batch_idx ON public.batch_audit_log(batch_id, created_at DESC);
GRANT SELECT ON public.batch_audit_log TO authenticated;
GRANT ALL ON public.batch_audit_log TO service_role;
ALTER TABLE public.batch_audit_log ENABLE ROW LEVEL SECURITY;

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
CREATE TRIGGER batch_audit_ins AFTER INSERT ON public.paddy_batches FOR EACH ROW EXECUTE FUNCTION public.tr_audit_batch();
CREATE TRIGGER batch_audit_upd AFTER UPDATE ON public.paddy_batches FOR EACH ROW EXECUTE FUNCTION public.tr_audit_batch();
CREATE TRIGGER batch_audit_del AFTER DELETE ON public.paddy_batches FOR EACH ROW EXECUTE FUNCTION public.tr_audit_batch();

CREATE OR REPLACE FUNCTION public.tr_audit_intake() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  PERFORM public.write_batch_audit(NEW.batch_id, 'intake_recorded', 'intake',
    'Truck '||COALESCE(NEW.truck_number,'—')||' · gross '||NEW.gross_weight_qtl||' qtl · net '||NEW.net_quantity_qtl||' qtl',
    to_jsonb(NEW));
  RETURN NEW;
END $$;
CREATE TRIGGER batch_audit_intake AFTER INSERT ON public.paddy_intakes FOR EACH ROW EXECUTE FUNCTION public.tr_audit_intake();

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
CREATE TRIGGER batch_audit_proc AFTER INSERT ON public.procurements FOR EACH ROW EXECUTE FUNCTION public.tr_audit_proc();

CREATE OR REPLACE FUNCTION public.tr_audit_prod() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  PERFORM public.write_batch_audit(NEW.batch_id, 'production_run', 'production_run',
    'Milled '||NEW.paddy_used_qtl||' qtl → rice '||NEW.rice_qtl||' qtl ('||COALESCE(round(NEW.recovery_pct::numeric,1)::text,'—')||'% recovery)',
    to_jsonb(NEW));
  RETURN NEW;
END $$;
CREATE TRIGGER batch_audit_prod AFTER INSERT ON public.production_runs FOR EACH ROW EXECUTE FUNCTION public.tr_audit_prod();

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
CREATE TRIGGER prod_update_apply_t AFTER UPDATE ON public.production_runs
  FOR EACH ROW EXECUTE FUNCTION public.prod_update_apply();

ALTER TABLE public.supplier_payments ADD COLUMN batch_id uuid REFERENCES public.paddy_batches(id) ON DELETE SET NULL;
ALTER TABLE public.collections      ADD COLUMN batch_id uuid REFERENCES public.paddy_batches(id) ON DELETE SET NULL;
ALTER TABLE public.sales            ADD COLUMN batch_id uuid REFERENCES public.paddy_batches(id) ON DELETE SET NULL;

CREATE INDEX sp_batch_idx   ON public.supplier_payments(batch_id);
CREATE INDEX coll_batch_idx ON public.collections(batch_id);
CREATE INDEX sales_batch_idx ON public.sales(batch_id);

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

DO $do$
DECLARE t text;
  tables text[] := ARRAY['paddy_batches','paddy_intakes','procurements','production_runs','sales','collections','customers','suppliers','supplier_payments','expenses','govt_agencies','govt_obligations','inventory','batch_audit_log'];
BEGIN
  FOREACH t IN ARRAY tables LOOP
    EXECUTE format('CREATE POLICY %I ON public.%I FOR SELECT TO authenticated USING (true)', t||'_read_all', t);
    EXECUTE format('CREATE POLICY %I ON public.%I FOR ALL TO authenticated USING (true) WITH CHECK (true)', t||'_write_all', t);
  END LOOP;
END $do$;

CREATE OR REPLACE FUNCTION public.tr_audit_sale()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $$
DECLARE party text;
BEGIN
  IF NEW.dispatch_type = 'sale' AND NEW.customer_id IS NOT NULL THEN
    SELECT name INTO party FROM public.customers WHERE id = NEW.customer_id;
  ELSIF NEW.agency_id IS NOT NULL THEN
    SELECT name INTO party FROM public.govt_agencies WHERE id = NEW.agency_id;
  END IF;
  PERFORM public.write_batch_audit(
    NEW.batch_id, 'sale_recorded', 'sale',
    'Sold '||NEW.quantity_qtl||' qtl '||replace(NEW.product::text,'_',' ')||
      ' · '||replace(NEW.dispatch_type::text,'_',' ')||
      COALESCE(' · '||party,'')||
      COALESCE(' · ₹'||NEW.total_amount,''),
    to_jsonb(NEW)
  );
  RETURN NEW;
END $$;
CREATE TRIGGER tr_audit_sale AFTER INSERT ON public.sales FOR EACH ROW WHEN (NEW.batch_id IS NOT NULL) EXECUTE FUNCTION public.tr_audit_sale();

CREATE OR REPLACE FUNCTION public.tr_audit_prod_update()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $$
BEGIN
  IF (NEW.rice_qtl + NEW.bran_qtl + NEW.broken_rice_qtl + NEW.husk_qtl) >
     (OLD.rice_qtl + OLD.bran_qtl + OLD.broken_rice_qtl + OLD.husk_qtl) THEN
    PERFORM public.write_batch_audit(
      NEW.batch_id, 'output_recorded', 'production_run',
      'Output recorded · rice '||NEW.rice_qtl||' qtl · bran '||NEW.bran_qtl||
        ' qtl · broken '||NEW.broken_rice_qtl||' qtl · husk '||NEW.husk_qtl||
        ' qtl ('||COALESCE(round(NEW.recovery_pct::numeric,1)::text,'—')||'% recovery)',
      jsonb_build_object('old', to_jsonb(OLD), 'new', to_jsonb(NEW))
    );
  END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER tr_audit_prod_update AFTER UPDATE ON public.production_runs FOR EACH ROW EXECUTE FUNCTION public.tr_audit_prod_update();
ALTER TABLE public.paddy_batches ADD COLUMN IF NOT EXISTS storage_image_url text;

CREATE POLICY "godown_photos_auth_read" ON storage.objects FOR SELECT TO authenticated
  USING (bucket_id = 'godown-photos');
CREATE POLICY "godown_photos_auth_insert" ON storage.objects FOR INSERT TO authenticated
  WITH CHECK (bucket_id = 'godown-photos');
CREATE POLICY "godown_photos_auth_update" ON storage.objects FOR UPDATE TO authenticated
  USING (bucket_id = 'godown-photos');
CREATE POLICY "godown_photos_auth_delete" ON storage.objects FOR DELETE TO authenticated
  USING (bucket_id = 'godown-photos');

CREATE TABLE IF NOT EXISTS public.mill_settings (
  id INT PRIMARY KEY DEFAULT 1,
  opening_balances_set BOOLEAN NOT NULL DEFAULT false,
  opening_cash NUMERIC(14,2) NOT NULL DEFAULT 0,
  opening_bank NUMERIC(14,2) NOT NULL DEFAULT 0,
  set_at TIMESTAMPTZ,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  CONSTRAINT mill_settings_singleton CHECK (id = 1)
);

INSERT INTO public.mill_settings (id) VALUES (1) ON CONFLICT DO NOTHING;

GRANT SELECT, INSERT, UPDATE ON public.mill_settings TO authenticated;
GRANT ALL ON public.mill_settings TO service_role;

ALTER TABLE public.mill_settings ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "ms_read_all" ON public.mill_settings;
CREATE POLICY "ms_read_all" ON public.mill_settings FOR SELECT TO authenticated USING (true);

DROP POLICY IF EXISTS "ms_write_owner" ON public.mill_settings;
CREATE POLICY "ms_write_owner" ON public.mill_settings FOR UPDATE TO authenticated
  USING (public.is_owner(auth.uid())) WITH CHECK (public.is_owner(auth.uid()));

CREATE OR REPLACE VIEW public.cash_movements AS
  SELECT collections.receipt_date AS dt, 'in'::text AS direction, collections.amount, collections.payment_mode, 'Collection'::text AS source FROM collections
  UNION ALL
  SELECT supplier_payments.payment_date AS dt, 'out'::text AS direction, supplier_payments.amount, supplier_payments.payment_mode, 'Supplier Payment'::text AS source FROM supplier_payments
  UNION ALL
  SELECT expenses.expense_date AS dt, 'out'::text AS direction, expenses.amount, expenses.payment_mode, 'Expense'::text AS source FROM expenses
  UNION ALL
  SELECT procurements.created_at::date AS dt, 'out'::text AS direction, procurements.total_amount AS amount, procurements.payment_mode, 'Procurement'::text AS source FROM procurements WHERE procurements.payment_mode <> 'credit'::payment_mode
  UNION ALL
  SELECT COALESCE(ms.set_at::date, CURRENT_DATE) AS dt, 'in'::text AS direction, ms.opening_cash AS amount, 'cash'::payment_mode AS payment_mode, 'Opening Balance'::text AS source FROM public.mill_settings ms WHERE ms.opening_cash > 0
  UNION ALL
  SELECT COALESCE(ms.set_at::date, CURRENT_DATE) AS dt, 'in'::text AS direction, ms.opening_bank AS amount, 'bank'::payment_mode AS payment_mode, 'Opening Balance'::text AS source FROM public.mill_settings ms WHERE ms.opening_bank > 0;

CREATE OR REPLACE FUNCTION public.master_reset()
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF NOT public.is_owner(auth.uid()) THEN
    RAISE EXCEPTION 'Only the owner can perform a master reset';
  END IF;
  TRUNCATE TABLE
    public.batch_audit_log,
    public.collections,
    public.expenses,
    public.govt_obligations,
    public.paddy_intakes,
    public.procurements,
    public.production_runs,
    public.sales,
    public.supplier_payments,
    public.paddy_batches,
    public.customers,
    public.suppliers,
    public.govt_agencies
  RESTART IDENTITY CASCADE;
  UPDATE public.inventory SET quantity_qtl = 0, updated_at = now();
  UPDATE public.mill_settings SET opening_balances_set = false, opening_cash = 0, opening_bank = 0, set_at = NULL, updated_at = now() WHERE id = 1;
END $$;

GRANT EXECUTE ON FUNCTION public.master_reset() TO authenticated;
CREATE OR REPLACE FUNCTION public.master_reset()
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF NOT public.is_owner(auth.uid()) THEN
    RAISE EXCEPTION 'Only the owner can perform a master reset';
  END IF;
  TRUNCATE TABLE
    public.batch_audit_log,
    public.collections,
    public.expenses,
    public.govt_obligations,
    public.paddy_intakes,
    public.procurements,
    public.production_runs,
    public.sales,
    public.supplier_payments,
    public.paddy_batches,
    public.customers,
    public.suppliers,
    public.govt_agencies
  RESTART IDENTITY CASCADE;
  UPDATE public.inventory SET quantity_qtl = 0, updated_at = now() WHERE product IS NOT NULL;
  UPDATE public.mill_settings SET opening_balances_set = false, opening_cash = 0, opening_bank = 0, set_at = NULL, updated_at = now() WHERE id = 1;
END $$;
-- Bag size and number of bags already exist from previous run
-- Add production request fields to track owner's issue to production
ALTER TABLE public.paddy_batches
DROP COLUMN IF EXISTS assigned_operator_id,
DROP COLUMN IF EXISTS assigned_operator_name,
DROP COLUMN IF EXISTS production_request_date,
DROP COLUMN IF EXISTS production_request_by;

-- Add production request fields with quantity
ALTER TABLE public.paddy_batches
ADD COLUMN production_request_date timestamp,
ADD COLUMN production_request_by uuid,
ADD COLUMN production_request_quantity decimal;

-- Create index for fast filtering of batches ready for production
CREATE INDEX IF NOT EXISTS idx_paddy_batches_production_request ON public.paddy_batches(production_request_date);
-- Add rice_batches table with variety field for first-time data entry
CREATE TABLE IF NOT EXISTS public.rice_batches (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  batch_number TEXT NOT NULL UNIQUE,
  quantity_qtl NUMERIC(12,3) NOT NULL,
  remaining_qtl NUMERIC(12,3) NOT NULL,
  grade TEXT,
  variety TEXT,
  status batch_status NOT NULL DEFAULT 'available',
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

GRANT SELECT, INSERT, UPDATE, DELETE ON public.rice_batches TO authenticated;
GRANT ALL ON public.rice_batches TO service_role;
ALTER TABLE public.rice_batches ENABLE ROW LEVEL SECURITY;

DROP TRIGGER IF EXISTS trg_rb_u ON public.rice_batches;
CREATE TRIGGER trg_rb_u BEFORE UPDATE ON public.rice_batches FOR EACH ROW EXECUTE FUNCTION public.touch_updated_at();

-- Add rice_batches to master_reset function
CREATE OR REPLACE FUNCTION public.master_reset()
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF NOT public.is_owner(auth.uid()) THEN
    RAISE EXCEPTION 'Only the owner can perform a master reset';
  END IF;
  TRUNCATE TABLE
    public.batch_audit_log,
    public.collections,
    public.expenses,
    public.govt_obligations,
    public.paddy_intakes,
    public.procurements,
    public.production_runs,
    public.sales,
    public.supplier_payments,
    public.paddy_batches,
    public.rice_batches,
    public.customers,
    public.suppliers,
    public.govt_agencies,
    public.parties,
    public.loans
  RESTART IDENTITY CASCADE;
  UPDATE public.inventory SET quantity_qtl = 0, updated_at = now() WHERE product IS NOT NULL;
  UPDATE public.mill_settings SET opening_balances_set = false, opening_cash = 0, opening_bank = 0, set_at = NULL, updated_at = now() WHERE id = 1;
END $$;

GRANT EXECUTE ON FUNCTION public.master_reset() TO authenticated;
-- Create collection_category ENUM
CREATE TYPE collection_category AS ENUM (
  'rice_sale',
  'byproduct_sale',
  'advance_received',
  'refund_settlement',
  'loan_repayment',
  'other'
);

-- Add collection_category column to collections table
ALTER TABLE collections ADD COLUMN collection_category collection_category NOT NULL DEFAULT 'rice_sale';

-- Update collections table to use party_id instead of customer_id if not already done
-- First, check if customer_id exists and migrate data if needed
DO $$ 
BEGIN
  IF EXISTS (SELECT 1 FROM information_schema.columns WHERE table_name='collections' AND column_name='customer_id') THEN
    -- Add party_id column if it doesn't exist
    IF NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_name='collections' AND column_name='party_id') THEN
      ALTER TABLE collections ADD COLUMN party_id UUID REFERENCES parties(id) ON DELETE SET NULL;
      
      -- Migrate customer_id to party_id by finding matching parties
      UPDATE collections c
      SET party_id = p.id
      FROM parties p
      WHERE p.id = (
        SELECT id FROM customers WHERE id = c.customer_id LIMIT 1
      );
    END IF;
  END IF;
END $$;

-- Create index for collection_category
CREATE INDEX IF NOT EXISTS idx_collections_category ON collections(collection_category);
CREATE INDEX IF NOT EXISTS idx_collections_party_id ON collections(party_id);
-- Add default_collection_category column to parties table
ALTER TABLE parties ADD COLUMN default_collection_category collection_category NOT NULL DEFAULT 'rice_sale';

-- Create index for faster lookups
CREATE INDEX IF NOT EXISTS idx_parties_default_collection_category ON parties(default_collection_category);
ALTER TABLE public.paddy_batches
  ADD COLUMN IF NOT EXISTS owner_party_id UUID REFERENCES public.parties(id) ON DELETE SET NULL;

CREATE INDEX IF NOT EXISTS idx_paddy_batches_owner_party_id ON public.paddy_batches(owner_party_id);

-- Backfill owner_party_id for existing private intake batches by matching owner_name to parties
INSERT INTO public.parties (name, party_category)
SELECT DISTINCT b.owner_name, 'supplier'
FROM public.paddy_batches b
WHERE b.owner_type = 'private'
  AND NOT EXISTS (SELECT 1 FROM public.parties p WHERE p.name = b.owner_name);

UPDATE public.paddy_batches b
SET owner_party_id = p.id
FROM public.parties p
WHERE b.owner_type = 'private'
  AND b.owner_party_id IS NULL
  AND p.name = b.owner_name;
CREATE TYPE public.loan_party_type AS ENUM ('borrower', 'lender');

CREATE TABLE public.loans (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  loan_date DATE NOT NULL DEFAULT CURRENT_DATE,
  party_type public.loan_party_type NOT NULL,
  party_id UUID REFERENCES public.parties(id) ON DELETE SET NULL,
  party_name TEXT NOT NULL,
  amount NUMERIC(14,2) NOT NULL,
  interest_rate NUMERIC(6,2) NOT NULL DEFAULT 0,
  payment_mode public.payment_mode NOT NULL,
  notes TEXT,
  created_by UUID REFERENCES auth.users(id),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

GRANT SELECT, INSERT, UPDATE, DELETE ON public.loans TO authenticated;
GRANT ALL ON public.loans TO service_role;
ALTER TABLE public.loans ENABLE ROW LEVEL SECURITY;

CREATE TRIGGER trg_loans_u BEFORE UPDATE ON public.loans FOR EACH ROW EXECUTE FUNCTION public.touch_updated_at();

CREATE OR REPLACE VIEW public.cash_movements AS
  SELECT collections.receipt_date AS dt, 'in'::text AS direction, collections.amount, collections.payment_mode, 'Collection'::text AS source FROM collections
  UNION ALL
  SELECT supplier_payments.payment_date AS dt, 'out'::text AS direction, supplier_payments.amount, supplier_payments.payment_mode, 'Supplier Payment'::text AS source FROM supplier_payments
  UNION ALL
  SELECT expenses.expense_date AS dt, 'out'::text AS direction, expenses.amount, expenses.payment_mode, 'Expense'::text AS source FROM expenses
  UNION ALL
  SELECT procurements.created_at::date AS dt, 'out'::text AS direction, procurements.total_amount AS amount, procurements.payment_mode, 'Procurement'::text AS source FROM procurements WHERE procurements.payment_mode <> 'credit'::payment_mode
  UNION ALL
  SELECT loans.loan_date AS dt,
         CASE WHEN loans.party_type = 'borrower' THEN 'in'::text ELSE 'out'::text END AS direction,
         loans.amount,
         loans.payment_mode,
         CASE WHEN loans.party_type = 'borrower' THEN 'Loan Borrowed'::text ELSE 'Loan Lent'::text END AS source
    FROM loans
  UNION ALL
  SELECT COALESCE(ms.set_at::date, CURRENT_DATE) AS dt, 'in'::text AS direction, ms.opening_cash AS amount, 'cash'::payment_mode AS payment_mode, 'Opening Balance'::text AS source FROM public.mill_settings ms WHERE ms.opening_cash > 0
  UNION ALL
  SELECT COALESCE(ms.set_at::date, CURRENT_DATE) AS dt, 'in'::text AS direction, ms.opening_bank AS amount, 'bank'::payment_mode AS payment_mode, 'Opening Balance'::text AS source FROM public.mill_settings ms WHERE ms.opening_bank > 0;
-- Add party_category ENUM for both customers and expenses
CREATE TYPE public.party_category AS ENUM ('supplier', 'customer', 'service_provider', 'government', 'own');

-- Update expense_category ENUM with rice mill-specific categories
ALTER TYPE public.expense_category RENAME TO expense_category_old;

CREATE TYPE public.expense_category AS ENUM (
  'labour',
  'raw_materials',
  'diesel',
  'electricity',
  'maintenance',
  'transport',
  'packaging',
  'processing',
  'utilities',
  'miscellaneous'
);

-- Update expenses table to use new category type and add party fields
ALTER TABLE public.expenses
  ALTER COLUMN category DROP DEFAULT,
  ALTER COLUMN category TYPE public.expense_category USING 'miscellaneous'::public.expense_category,
  ALTER COLUMN category SET DEFAULT 'labour'::public.expense_category,
  ADD COLUMN party_name TEXT,
  ADD COLUMN party_category public.party_category DEFAULT 'supplier';

-- Add party_category to customers table
ALTER TABLE public.customers
  ADD COLUMN party_category public.party_category DEFAULT 'customer';

-- Drop old expense_category type
DROP TYPE public.expense_category_old;

-- Create index for faster lookups
CREATE INDEX idx_expenses_party_category ON public.expenses(party_category);
CREATE INDEX idx_customers_party_category ON public.customers(party_category);
ALTER TABLE public.sales
  ADD COLUMN IF NOT EXISTS party_id UUID REFERENCES public.parties(id) ON DELETE SET NULL;

CREATE INDEX IF NOT EXISTS idx_sales_party_id ON public.sales(party_id);

-- Backfill party_id for existing sales from customer names
INSERT INTO public.parties (name, party_category)
SELECT c.name, 'customer'
FROM public.customers c
WHERE NOT EXISTS (SELECT 1 FROM public.parties p WHERE p.name = c.name)
GROUP BY c.name;

UPDATE public.sales s
SET party_id = p.id
FROM public.customers c
JOIN public.parties p ON p.name = c.name
WHERE s.customer_id = c.id
  AND s.party_id IS NULL;
-- Create parties table for expense parties
CREATE TABLE public.parties (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  name TEXT NOT NULL UNIQUE,
  party_category public.party_category NOT NULL DEFAULT 'supplier',
  default_expense_category public.expense_category NOT NULL DEFAULT 'labour',
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

GRANT SELECT, INSERT, UPDATE, DELETE ON public.parties TO authenticated;
GRANT ALL ON public.parties TO service_role;
ALTER TABLE public.parties ENABLE ROW LEVEL SECURITY;

CREATE TRIGGER trg_parties_u BEFORE UPDATE ON public.parties FOR EACH ROW EXECUTE FUNCTION public.touch_updated_at();

-- Update expenses table to reference parties
ALTER TABLE public.expenses
  DROP COLUMN IF EXISTS party_name,
  DROP COLUMN IF EXISTS party_category,
  ADD COLUMN party_id UUID REFERENCES public.parties(id) ON DELETE SET NULL;

CREATE INDEX idx_expenses_party_id ON public.expenses(party_id);
BEGIN;

CREATE TABLE IF NOT EXISTS public.interest_calculations (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  loan_id UUID NOT NULL REFERENCES public.loans(id) ON DELETE CASCADE,
  due_date DATE NOT NULL,
  principal_amount NUMERIC(14,2) NOT NULL,
  interest_rate NUMERIC(6,2) NOT NULL,
  interest_amount NUMERIC(14,2) NOT NULL,
  status TEXT NOT NULL DEFAULT 'pending',
  paid_at TIMESTAMPTZ,
  notes TEXT,
  created_by UUID REFERENCES auth.users(id),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

GRANT SELECT, INSERT, UPDATE, DELETE ON public.interest_calculations TO authenticated;
GRANT ALL ON public.interest_calculations TO service_role;
ALTER TABLE public.interest_calculations ENABLE ROW LEVEL SECURITY;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1
    FROM pg_policy
    WHERE polname = 'interest_calculations_auth_all'
      AND polrelid = 'public.interest_calculations'::regclass
  ) THEN
    CREATE POLICY "interest_calculations_auth_all" ON public.interest_calculations FOR ALL TO authenticated USING (true) WITH CHECK (true);
  END IF;
END;
$$;

CREATE INDEX IF NOT EXISTS interest_calculations_loan_idx ON public.interest_calculations(loan_id, due_date DESC);

COMMIT;
BEGIN;

CREATE TABLE IF NOT EXISTS public.paddy_production_issues (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  batch_id UUID NOT NULL REFERENCES public.paddy_batches(id) ON DELETE CASCADE,
  quantity_qtl NUMERIC(12,3) NOT NULL,
  notes TEXT,
  created_by UUID REFERENCES auth.users(id),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

GRANT SELECT, INSERT, UPDATE, DELETE ON public.paddy_production_issues TO authenticated;
GRANT ALL ON public.paddy_production_issues TO service_role;
ALTER TABLE public.paddy_production_issues ENABLE ROW LEVEL SECURITY;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1
    FROM pg_policy
    WHERE polname = 'ppi_read_write'
      AND polrelid = 'public.paddy_production_issues'::regclass
  ) THEN
    CREATE POLICY ppi_read_write ON public.paddy_production_issues FOR ALL TO authenticated USING (true) WITH CHECK (true);
  END IF;
END;
$$;

CREATE INDEX IF NOT EXISTS paddy_production_issues_batch_idx ON public.paddy_production_issues(batch_id, created_at DESC);

COMMIT;
