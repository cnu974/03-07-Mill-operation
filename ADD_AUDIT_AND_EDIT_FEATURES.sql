-- Create generic transaction audit log table for tracking all edits
CREATE TABLE IF NOT EXISTS public.transaction_audit_log (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  record_type TEXT NOT NULL,
  record_id UUID NOT NULL,
  action TEXT NOT NULL,
  entity TEXT NOT NULL,
  summary TEXT NOT NULL,
  old_values JSONB,
  new_values JSONB,
  actor_id UUID REFERENCES auth.users(id),
  actor_email TEXT,
  actor_roles TEXT[],
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX transaction_audit_record_idx ON public.transaction_audit_log(record_type, record_id, created_at DESC);
CREATE INDEX transaction_audit_actor_idx ON public.transaction_audit_log(actor_id, created_at DESC);
GRANT SELECT ON public.transaction_audit_log TO authenticated;
GRANT ALL ON public.transaction_audit_log TO service_role;
ALTER TABLE public.transaction_audit_log ENABLE ROW LEVEL SECURITY;

-- Create RLS policy for transaction_audit_log
CREATE POLICY audit_log_select_policy ON public.transaction_audit_log
  FOR SELECT USING (true);

-- Add updated_at column to transaction tables if not exists
ALTER TABLE public.expenses ADD COLUMN IF NOT EXISTS updated_at TIMESTAMPTZ DEFAULT now();
ALTER TABLE public.collections ADD COLUMN IF NOT EXISTS updated_at TIMESTAMPTZ DEFAULT now();
ALTER TABLE public.sales ADD COLUMN IF NOT EXISTS updated_at TIMESTAMPTZ DEFAULT now();
ALTER TABLE public.loans ADD COLUMN IF NOT EXISTS updated_at TIMESTAMPTZ DEFAULT now();
ALTER TABLE public.parties ADD COLUMN IF NOT EXISTS updated_by UUID REFERENCES auth.users(id);

-- Create function to log transaction edits
CREATE OR REPLACE FUNCTION public.write_transaction_audit(
  p_record_type TEXT,
  p_record_id UUID,
  p_action TEXT,
  p_entity TEXT,
  p_summary TEXT,
  p_old_values JSONB DEFAULT NULL,
  p_new_values JSONB DEFAULT NULL
)
RETURNS void AS $$
DECLARE
  v_user_id UUID;
  v_user_email TEXT;
  v_user_roles TEXT[];
BEGIN
  v_user_id := auth.uid();
  SELECT email INTO v_user_email FROM auth.users WHERE id = v_user_id;
  SELECT ARRAY_AGG(role) INTO v_user_roles FROM auth.user_roles WHERE user_id = v_user_id;

  INSERT INTO public.transaction_audit_log(
    record_type,
    record_id,
    action,
    entity,
    summary,
    old_values,
    new_values,
    actor_id,
    actor_email,
    actor_roles
  ) VALUES (
    p_record_type,
    p_record_id,
    p_action,
    p_entity,
    p_summary,
    p_old_values,
    p_new_values,
    v_user_id,
    v_user_email,
    v_user_roles
  );
END;
$$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = public;

-- Create triggers for automatic audit logging on update
CREATE OR REPLACE FUNCTION public.tr_audit_expense() RETURNS trigger AS $$
BEGIN
  IF TG_OP = 'UPDATE' THEN
    PERFORM public.write_transaction_audit(
      'expense',
      NEW.id,
      'updated',
      'expense',
      'Expense updated: ' || COALESCE(NEW.notes, ''),
      row_to_json(OLD)::jsonb,
      row_to_json(NEW)::jsonb
    );
  ELSIF TG_OP = 'INSERT' THEN
    PERFORM public.write_transaction_audit(
      'expense',
      NEW.id,
      'created',
      'expense',
      'Expense created: ' || COALESCE(NEW.notes, ''),
      NULL::jsonb,
      row_to_json(NEW)::jsonb
    );
  ELSIF TG_OP = 'DELETE' THEN
    PERFORM public.write_transaction_audit(
      'expense',
      OLD.id,
      'deleted',
      'expense',
      'Expense deleted',
      row_to_json(OLD)::jsonb,
      NULL::jsonb
    );
  END IF;
  RETURN COALESCE(NEW, OLD);
END;
$$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = public;

DROP TRIGGER IF EXISTS audit_expense_upd ON public.expenses;
DROP TRIGGER IF EXISTS audit_expense_ins ON public.expenses;
DROP TRIGGER IF EXISTS audit_expense_del ON public.expenses;
CREATE TRIGGER audit_expense_ins AFTER INSERT ON public.expenses FOR EACH ROW EXECUTE FUNCTION public.tr_audit_expense();
CREATE TRIGGER audit_expense_upd AFTER UPDATE ON public.expenses FOR EACH ROW EXECUTE FUNCTION public.tr_audit_expense();
CREATE TRIGGER audit_expense_del AFTER DELETE ON public.expenses FOR EACH ROW EXECUTE FUNCTION public.tr_audit_expense();

-- Similar for collections
CREATE OR REPLACE FUNCTION public.tr_audit_collection() RETURNS trigger AS $$
BEGIN
  IF TG_OP = 'UPDATE' THEN
    PERFORM public.write_transaction_audit(
      'collection',
      NEW.id,
      'updated',
      'collection',
      'Collection updated',
      row_to_json(OLD)::jsonb,
      row_to_json(NEW)::jsonb
    );
  ELSIF TG_OP = 'INSERT' THEN
    PERFORM public.write_transaction_audit(
      'collection',
      NEW.id,
      'created',
      'collection',
      'Collection created',
      NULL::jsonb,
      row_to_json(NEW)::jsonb
    );
  ELSIF TG_OP = 'DELETE' THEN
    PERFORM public.write_transaction_audit(
      'collection',
      OLD.id,
      'deleted',
      'collection',
      'Collection deleted',
      row_to_json(OLD)::jsonb,
      NULL::jsonb
    );
  END IF;
  RETURN COALESCE(NEW, OLD);
END;
$$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = public;

DROP TRIGGER IF EXISTS audit_collection_upd ON public.collections;
DROP TRIGGER IF EXISTS audit_collection_ins ON public.collections;
DROP TRIGGER IF EXISTS audit_collection_del ON public.collections;
CREATE TRIGGER audit_collection_ins AFTER INSERT ON public.collections FOR EACH ROW EXECUTE FUNCTION public.tr_audit_collection();
CREATE TRIGGER audit_collection_upd AFTER UPDATE ON public.collections FOR EACH ROW EXECUTE FUNCTION public.tr_audit_collection();
CREATE TRIGGER audit_collection_del AFTER DELETE ON public.collections FOR EACH ROW EXECUTE FUNCTION public.tr_audit_collection();

-- Similar for sales
CREATE OR REPLACE FUNCTION public.tr_audit_sale() RETURNS trigger AS $$
BEGIN
  IF TG_OP = 'UPDATE' THEN
    PERFORM public.write_transaction_audit(
      'sale',
      NEW.id,
      'updated',
      'sale',
      'Sale updated',
      row_to_json(OLD)::jsonb,
      row_to_json(NEW)::jsonb
    );
  ELSIF TG_OP = 'INSERT' THEN
    PERFORM public.write_transaction_audit(
      'sale',
      NEW.id,
      'created',
      'sale',
      'Sale created',
      NULL::jsonb,
      row_to_json(NEW)::jsonb
    );
  ELSIF TG_OP = 'DELETE' THEN
    PERFORM public.write_transaction_audit(
      'sale',
      OLD.id,
      'deleted',
      'sale',
      'Sale deleted',
      row_to_json(OLD)::jsonb,
      NULL::jsonb
    );
  END IF;
  RETURN COALESCE(NEW, OLD);
END;
$$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = public;

DROP TRIGGER IF EXISTS audit_sale_upd ON public.sales;
DROP TRIGGER IF EXISTS audit_sale_ins ON public.sales;
DROP TRIGGER IF EXISTS audit_sale_del ON public.sales;
CREATE TRIGGER audit_sale_ins AFTER INSERT ON public.sales FOR EACH ROW EXECUTE FUNCTION public.tr_audit_sale();
CREATE TRIGGER audit_sale_upd AFTER UPDATE ON public.sales FOR EACH ROW EXECUTE FUNCTION public.tr_audit_sale();
CREATE TRIGGER audit_sale_del AFTER DELETE ON public.sales FOR EACH ROW EXECUTE FUNCTION public.tr_audit_sale();

-- Similar for loans
CREATE OR REPLACE FUNCTION public.tr_audit_loan() RETURNS trigger AS $$
BEGIN
  IF TG_OP = 'UPDATE' THEN
    PERFORM public.write_transaction_audit(
      'loan',
      NEW.id,
      'updated',
      'loan',
      'Loan updated',
      row_to_json(OLD)::jsonb,
      row_to_json(NEW)::jsonb
    );
  ELSIF TG_OP = 'INSERT' THEN
    PERFORM public.write_transaction_audit(
      'loan',
      NEW.id,
      'created',
      'loan',
      'Loan created',
      NULL::jsonb,
      row_to_json(NEW)::jsonb
    );
  ELSIF TG_OP = 'DELETE' THEN
    PERFORM public.write_transaction_audit(
      'loan',
      OLD.id,
      'deleted',
      'loan',
      'Loan deleted',
      row_to_json(OLD)::jsonb,
      NULL::jsonb
    );
  END IF;
  RETURN COALESCE(NEW, OLD);
END;
$$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = public;

DROP TRIGGER IF EXISTS audit_loan_upd ON public.loans;
DROP TRIGGER IF EXISTS audit_loan_ins ON public.loans;
DROP TRIGGER IF EXISTS audit_loan_del ON public.loans;
CREATE TRIGGER audit_loan_ins AFTER INSERT ON public.loans FOR EACH ROW EXECUTE FUNCTION public.tr_audit_loan();
CREATE TRIGGER audit_loan_upd AFTER UPDATE ON public.loans FOR EACH ROW EXECUTE FUNCTION public.tr_audit_loan();
CREATE TRIGGER audit_loan_del AFTER DELETE ON public.loans FOR EACH ROW EXECUTE FUNCTION public.tr_audit_loan();

-- Similar for parties
CREATE OR REPLACE FUNCTION public.tr_audit_party() RETURNS trigger AS $$
BEGIN
  IF TG_OP = 'UPDATE' THEN
    NEW.updated_by := auth.uid();
    NEW.updated_at := now();
    PERFORM public.write_transaction_audit(
      'party',
      NEW.id,
      'updated',
      'party',
      'Party updated: ' || NEW.name
    );
  ELSIF TG_OP = 'INSERT' THEN
    NEW.updated_by := auth.uid();
    PERFORM public.write_transaction_audit(
      'party',
      NEW.id,
      'created',
      'party',
      'Party created: ' || NEW.name
    );
  END IF;
  RETURN NEW;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = public;

DROP TRIGGER IF EXISTS audit_party_upd ON public.parties;
DROP TRIGGER IF EXISTS audit_party_ins ON public.parties;
CREATE TRIGGER audit_party_ins BEFORE INSERT ON public.parties FOR EACH ROW EXECUTE FUNCTION public.tr_audit_party();
CREATE TRIGGER audit_party_upd BEFORE UPDATE ON public.parties FOR EACH ROW EXECUTE FUNCTION public.tr_audit_party();
