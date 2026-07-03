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
