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
