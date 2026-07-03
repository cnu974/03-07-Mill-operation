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
