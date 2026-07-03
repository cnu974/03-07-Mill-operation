-- Add default_collection_category column to parties table
ALTER TABLE parties ADD COLUMN default_collection_category collection_category NOT NULL DEFAULT 'rice_sale';

-- Create index for faster lookups
CREATE INDEX IF NOT EXISTS idx_parties_default_collection_category ON parties(default_collection_category);
