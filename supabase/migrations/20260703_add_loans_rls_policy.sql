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
