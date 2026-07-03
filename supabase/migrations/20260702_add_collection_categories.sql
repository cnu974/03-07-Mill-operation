-- Create collection_category ENUM
CREATE TYPE collection_category AS ENUM (
  'rice_sale',
  'byproduct_sale',
  'advance_received',
  'refund_settlement',
  'loan_repayment',
  'other'
);

-- Add collection_category column to collections table
ALTER TABLE collections ADD COLUMN collection_category collection_category NOT NULL DEFAULT 'rice_sale';

-- Update collections table to use party_id instead of customer_id if not already done
-- First, check if customer_id exists and migrate data if needed
DO $$ 
BEGIN
  IF EXISTS (SELECT 1 FROM information_schema.columns WHERE table_name='collections' AND column_name='customer_id') THEN
    -- Add party_id column if it doesn't exist
    IF NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_name='collections' AND column_name='party_id') THEN
      ALTER TABLE collections ADD COLUMN party_id UUID REFERENCES parties(id) ON DELETE SET NULL;
      
      -- Migrate customer_id to party_id by finding matching parties
      UPDATE collections c
      SET party_id = p.id
      FROM parties p
      WHERE p.id = (
        SELECT id FROM customers WHERE id = c.customer_id LIMIT 1
      );
    END IF;
  END IF;
END $$;

-- Create index for collection_category
CREATE INDEX IF NOT EXISTS idx_collections_category ON collections(collection_category);
CREATE INDEX IF NOT EXISTS idx_collections_party_id ON collections(party_id);
