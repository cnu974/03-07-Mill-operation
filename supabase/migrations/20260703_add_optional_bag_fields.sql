-- Add optional bag fields to paddy_intakes
ALTER TABLE public.paddy_intakes
  ADD COLUMN IF NOT EXISTS number_of_bags integer;

ALTER TABLE public.paddy_intakes
  ADD COLUMN IF NOT EXISTS bag_size text;

-- These columns are intentionally nullable so the UI does not require them.
