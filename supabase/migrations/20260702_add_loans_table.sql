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
