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
