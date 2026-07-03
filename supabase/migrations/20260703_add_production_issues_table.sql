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
