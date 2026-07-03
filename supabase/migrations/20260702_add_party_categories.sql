-- Add party_category ENUM for both customers and expenses
CREATE TYPE public.party_category AS ENUM ('supplier', 'customer', 'service_provider', 'government', 'own');

-- Update expense_category ENUM with rice mill-specific categories
ALTER TYPE public.expense_category RENAME TO expense_category_old;

CREATE TYPE public.expense_category AS ENUM (
  'labour',
  'raw_materials',
  'diesel',
  'electricity',
  'maintenance',
  'transport',
  'packaging',
  'processing',
  'utilities',
  'miscellaneous'
);

-- Update expenses table to use new category type and add party fields
ALTER TABLE public.expenses
  ALTER COLUMN category DROP DEFAULT,
  ALTER COLUMN category TYPE public.expense_category USING 'miscellaneous'::public.expense_category,
  ALTER COLUMN category SET DEFAULT 'labour'::public.expense_category,
  ADD COLUMN party_name TEXT,
  ADD COLUMN party_category public.party_category DEFAULT 'supplier';

-- Add party_category to customers table
ALTER TABLE public.customers
  ADD COLUMN party_category public.party_category DEFAULT 'customer';

-- Drop old expense_category type
DROP TYPE public.expense_category_old;

-- Create index for faster lookups
CREATE INDEX idx_expenses_party_category ON public.expenses(party_category);
CREATE INDEX idx_customers_party_category ON public.customers(party_category);
