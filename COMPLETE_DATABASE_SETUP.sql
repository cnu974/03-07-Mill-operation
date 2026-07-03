-- ============================================================================
-- COMPLETE SQL SETUP FOR PARTY MANAGEMENT IN RICE MILL OPERATIONS
-- Run this entire script in your Supabase SQL editor
-- ============================================================================

-- Step 1: Create party_category ENUM (only if it doesn't exist)
DO $$ BEGIN
  CREATE TYPE public.party_category AS ENUM ('supplier', 'customer', 'service_provider', 'government', 'own');
EXCEPTION WHEN duplicate_object THEN NULL;
END $$;

-- Step 2: Create collection_category ENUM (only if it doesn't exist)
DO $$ BEGIN
  CREATE TYPE public.collection_category AS ENUM (
    'rice_sale',
    'byproduct_sale',
    'advance_received',
    'refund_settlement',
    'loan_repayment',
    'other'
  );
EXCEPTION WHEN duplicate_object THEN NULL;
END $$;

-- Step 3: Create parties table
CREATE TABLE IF NOT EXISTS public.parties (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  name TEXT NOT NULL UNIQUE,
  party_category public.party_category NOT NULL DEFAULT 'supplier',
  default_expense_category public.expense_category NOT NULL DEFAULT 'labour',
  default_collection_category public.collection_category NOT NULL DEFAULT 'rice_sale',
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- Step 4: Grant permissions on parties table
GRANT SELECT, INSERT, UPDATE, DELETE ON public.parties TO authenticated;
GRANT ALL ON public.parties TO service_role;
ALTER TABLE public.parties ENABLE ROW LEVEL SECURITY;

-- Step 5: Create trigger for updated_at (if it doesn't exist)
DROP TRIGGER IF EXISTS trg_parties_u ON public.parties;
CREATE TRIGGER trg_parties_u BEFORE UPDATE ON public.parties FOR EACH ROW EXECUTE FUNCTION public.touch_updated_at();

-- Step 7: Update expenses table to add party_id
ALTER TABLE public.expenses
  ADD COLUMN IF NOT EXISTS party_id UUID REFERENCES public.parties(id) ON DELETE SET NULL;

-- Step 8: Create indexes for expenses
CREATE INDEX IF NOT EXISTS idx_expenses_party_id ON public.expenses(party_id);

-- Step 9: Add party_category to customers table if not exists
ALTER TABLE public.customers
  ADD COLUMN IF NOT EXISTS party_category public.party_category DEFAULT 'customer';

-- Step 10: Update collections table to use party_id and add collection_category
ALTER TABLE public.collections
  ADD COLUMN IF NOT EXISTS party_id UUID REFERENCES public.parties(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS collection_category public.collection_category NOT NULL DEFAULT 'rice_sale';

-- Step 11: Create indexes for collections
CREATE INDEX IF NOT EXISTS idx_collections_category ON public.collections(collection_category);
CREATE INDEX IF NOT EXISTS idx_collections_party_id ON public.collections(party_id);
CREATE INDEX IF NOT EXISTS idx_customers_party_category ON public.customers(party_category);
CREATE INDEX IF NOT EXISTS idx_parties_default_collection_category ON public.parties(default_collection_category);

-- Step 12: Enable RLS on collections if needed
ALTER TABLE public.collections ENABLE ROW LEVEL SECURITY;

-- ============================================================================
-- YOUR TABLES ARE NOW READY!
-- ============================================================================
-- You can now:
-- 1. Add parties via the "+ Add Party" button in Expenses page
-- 2. Add parties via the "+ Add Party" button in Collections page
-- 3. Select parties from dropdowns
-- 4. Default expense/collection categories will auto-populate
-- ============================================================================
