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
