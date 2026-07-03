-- Reordered, idempotent schema for a fresh Supabase project
-- Run this file first in the Supabase SQL editor or via psql.
-- It ensures extensions, types and base tables (including customers) exist.

-- 1) Extensions
CREATE EXTENSION IF NOT EXISTS pgcrypto;

-- 2) Enums (idempotent) — use DO blocks so SQL Editor compatibility is maximized
DO $$ BEGIN IF NOT EXISTS (SELECT 1 FROM pg_type WHERE typname = 'app_role') THEN
  CREATE TYPE public.app_role AS ENUM ('owner','intake_clerk','procurement_manager','production_operator','sales_executive','accounts');
END IF; END $$;
DO $$ BEGIN IF NOT EXISTS (SELECT 1 FROM pg_type WHERE typname = 'owner_type') THEN
  CREATE TYPE public.owner_type AS ENUM ('government','private');
END IF; END $$;
DO $$ BEGIN IF NOT EXISTS (SELECT 1 FROM pg_type WHERE typname = 'batch_status') THEN
  CREATE TYPE public.batch_status AS ENUM ('available','drying','in_production','consumed');
END IF; END $$;
DO $$ BEGIN IF NOT EXISTS (SELECT 1 FROM pg_type WHERE typname = 'storage_choice') THEN
  CREATE TYPE public.storage_choice AS ENUM ('stored','drying','direct_production');
END IF; END $$;
DO $$ BEGIN IF NOT EXISTS (SELECT 1 FROM pg_type WHERE typname = 'payment_mode') THEN
  CREATE TYPE public.payment_mode AS ENUM ('cash','bank','upi','cheque','credit');
END IF; END $$;
DO $$ BEGIN IF NOT EXISTS (SELECT 1 FROM pg_type WHERE typname = 'product_type') THEN
  CREATE TYPE public.product_type AS ENUM ('paddy','rice','bran','broken_rice','husk');
END IF; END $$;
DO $$ BEGIN IF NOT EXISTS (SELECT 1 FROM pg_type WHERE typname = 'dispatch_type') THEN
  CREATE TYPE public.dispatch_type AS ENUM ('sale','government_return');
END IF; END $$;
DO $$ BEGIN IF NOT EXISTS (SELECT 1 FROM pg_type WHERE typname = 'expense_category') THEN
  CREATE TYPE public.expense_category AS ENUM ('labour','raw_materials','diesel','electricity','maintenance','transport','packaging','processing','utilities','miscellaneous');
END IF; END $$;
DO $$ BEGIN IF NOT EXISTS (SELECT 1 FROM pg_type WHERE typname = 'collection_category') THEN
  CREATE TYPE public.collection_category AS ENUM ('rice_sale','byproduct_sale','advance_received','refund_settlement','loan_repayment','other');
END IF; END $$;
DO $$ BEGIN IF NOT EXISTS (SELECT 1 FROM pg_type WHERE typname = 'party_category') THEN
  CREATE TYPE public.party_category AS ENUM ('supplier','customer','service_provider','government','own');
END IF; END $$;
DO $$ BEGIN IF NOT EXISTS (SELECT 1 FROM pg_type WHERE typname = 'loan_party_type') THEN
  CREATE TYPE public.loan_party_type AS ENUM ('borrower','lender');
END IF; END $$;

-- 3) Utility functions used by triggers
CREATE OR REPLACE FUNCTION public.touch_updated_at()
RETURNS TRIGGER LANGUAGE plpgsql AS $$ BEGIN NEW.updated_at = now(); RETURN NEW; END; $$;

-- 4) Profiles + roles (auth.users assumed present in Supabase)
CREATE TABLE IF NOT EXISTS public.profiles (
  id UUID PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
  username TEXT UNIQUE,
  full_name TEXT,
  email TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
GRANT SELECT, INSERT, UPDATE ON public.profiles TO authenticated;
GRANT ALL ON public.profiles TO service_role;
ALTER TABLE public.profiles ENABLE ROW LEVEL SECURITY;

CREATE TABLE IF NOT EXISTS public.user_roles (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  role app_role NOT NULL,
  UNIQUE (user_id, role)
);
GRANT SELECT ON public.user_roles TO authenticated;
GRANT ALL ON public.user_roles TO service_role;
ALTER TABLE public.user_roles ENABLE ROW LEVEL SECURITY;

CREATE OR REPLACE FUNCTION public.has_role(_user_id uuid, _role app_role)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT EXISTS (SELECT 1 FROM public.user_roles WHERE user_id = _user_id AND role = _role)
$$;

CREATE OR REPLACE FUNCTION public.is_owner(_user_id uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT EXISTS (SELECT 1 FROM public.user_roles WHERE user_id = _user_id AND role = 'owner')
$$;

-- 5) Core parties/customers/suppliers/agents (create before collections/sales)
CREATE TABLE IF NOT EXISTS public.suppliers (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  name TEXT NOT NULL, phone TEXT, address TEXT, gstin TEXT,
  outstanding NUMERIC(14,2) NOT NULL DEFAULT 0,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(), updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
GRANT SELECT, INSERT, UPDATE, DELETE ON public.suppliers TO authenticated;
GRANT ALL ON public.suppliers TO service_role;
ALTER TABLE public.suppliers ENABLE ROW LEVEL SECURITY;
DROP TRIGGER IF EXISTS trg_s_u ON public.suppliers;
CREATE TRIGGER trg_s_u BEFORE UPDATE ON public.suppliers FOR EACH ROW EXECUTE FUNCTION public.touch_updated_at();

CREATE TABLE IF NOT EXISTS public.customers (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  name TEXT NOT NULL, phone TEXT, address TEXT, gstin TEXT,
  outstanding NUMERIC(14,2) NOT NULL DEFAULT 0,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(), updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
GRANT SELECT, INSERT, UPDATE, DELETE ON public.customers TO authenticated;
GRANT ALL ON public.customers TO service_role;
ALTER TABLE public.customers ENABLE ROW LEVEL SECURITY;
DROP TRIGGER IF EXISTS trg_c_u ON public.customers;
CREATE TRIGGER trg_c_u BEFORE UPDATE ON public.customers FOR EACH ROW EXECUTE FUNCTION public.touch_updated_at();

CREATE TABLE IF NOT EXISTS public.govt_agencies (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  name TEXT NOT NULL, contact TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
GRANT SELECT, INSERT, UPDATE, DELETE ON public.govt_agencies TO authenticated;
GRANT ALL ON public.govt_agencies TO service_role;
ALTER TABLE public.govt_agencies ENABLE ROW LEVEL SECURITY;

-- Parties table (used by later migrations)
CREATE TABLE IF NOT EXISTS public.parties (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  name TEXT NOT NULL UNIQUE,
  party_category public.party_category NOT NULL DEFAULT 'supplier',
  default_expense_category public.expense_category NOT NULL DEFAULT 'labour',
  default_collection_category public.collection_category NOT NULL DEFAULT 'rice_sale',
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
GRANT SELECT, INSERT, UPDATE, DELETE ON public.parties TO authenticated;
GRANT ALL ON public.parties TO service_role;
ALTER TABLE public.parties ENABLE ROW LEVEL SECURITY;
DROP TRIGGER IF EXISTS trg_parties_u ON public.parties;
CREATE TRIGGER trg_parties_u BEFORE UPDATE ON public.parties FOR EACH ROW EXECUTE FUNCTION public.touch_updated_at();

-- 6) Paddy batches and related tables
CREATE SEQUENCE IF NOT EXISTS public.batch_seq START 1;

CREATE TABLE IF NOT EXISTS public.paddy_batches (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  batch_number TEXT NOT NULL UNIQUE,
  owner_type owner_type NOT NULL,
  owner_name TEXT NOT NULL,
  govt_agency_id UUID REFERENCES public.govt_agencies(id),
  variety TEXT,
  net_quantity_qtl NUMERIC(12,3) NOT NULL,
  remaining_qtl NUMERIC(12,3) NOT NULL,
  moisture_pct NUMERIC(5,2),
  storage_choice storage_choice NOT NULL,
  location TEXT,
  status batch_status NOT NULL DEFAULT 'available',
  owner_party_id UUID REFERENCES public.parties(id) ON DELETE SET NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
GRANT SELECT, INSERT, UPDATE, DELETE ON public.paddy_batches TO authenticated;
GRANT ALL ON public.paddy_batches TO service_role;
ALTER TABLE public.paddy_batches ENABLE ROW LEVEL SECURITY;
DROP TRIGGER IF EXISTS trg_b_u ON public.paddy_batches;
CREATE TRIGGER trg_b_u BEFORE UPDATE ON public.paddy_batches FOR EACH ROW EXECUTE FUNCTION public.touch_updated_at();

CREATE TABLE IF NOT EXISTS public.paddy_intakes (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  batch_id UUID NOT NULL REFERENCES public.paddy_batches(id) ON DELETE CASCADE,
  intake_date DATE NOT NULL DEFAULT CURRENT_DATE,
  truck_number TEXT,
  gross_weight_qtl NUMERIC(12,3) NOT NULL,
  tare_weight_qtl NUMERIC(12,3) NOT NULL DEFAULT 0,
  deduction_qtl NUMERIC(12,3) NOT NULL DEFAULT 0,
  net_quantity_qtl NUMERIC(12,3) NOT NULL,
  moisture_pct NUMERIC(5,2),
  remarks TEXT,
  photo_urls TEXT[] DEFAULT '{}',
  created_by UUID REFERENCES auth.users(id),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
GRANT SELECT, INSERT, UPDATE, DELETE ON public.paddy_intakes TO authenticated;
GRANT ALL ON public.paddy_intakes TO service_role;
ALTER TABLE public.paddy_intakes ENABLE ROW LEVEL SECURITY;

-- 7) Inventory and productions
CREATE TABLE IF NOT EXISTS public.inventory (
  product product_type PRIMARY KEY,
  quantity_qtl NUMERIC(14,3) NOT NULL DEFAULT 0,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
GRANT SELECT ON public.inventory TO authenticated;
GRANT ALL ON public.inventory TO service_role;
ALTER TABLE public.inventory ENABLE ROW LEVEL SECURITY;
INSERT INTO public.inventory (product) SELECT p FROM (VALUES ('paddy'::product_type),('rice'::product_type),('bran'::product_type),('broken_rice'::product_type),('husk'::product_type)) AS v(p)
ON CONFLICT DO NOTHING;

CREATE TABLE IF NOT EXISTS public.production_runs (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  run_date DATE NOT NULL DEFAULT CURRENT_DATE,
  batch_id UUID NOT NULL REFERENCES public.paddy_batches(id),
  paddy_used_qtl NUMERIC(12,3) NOT NULL,
  rice_qtl NUMERIC(12,3) NOT NULL DEFAULT 0,
  bran_qtl NUMERIC(12,3) NOT NULL DEFAULT 0,
  broken_rice_qtl NUMERIC(12,3) NOT NULL DEFAULT 0,
  husk_qtl NUMERIC(12,3) NOT NULL DEFAULT 0,
  recovery_pct NUMERIC(6,2) GENERATED ALWAYS AS (
    CASE WHEN paddy_used_qtl > 0 THEN ROUND((rice_qtl / paddy_used_qtl)*100, 2) ELSE 0 END
  ) STORED,
  notes TEXT,
  created_by UUID REFERENCES auth.users(id),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
GRANT SELECT, INSERT, UPDATE, DELETE ON public.production_runs TO authenticated;
GRANT ALL ON public.production_runs TO service_role;
ALTER TABLE public.production_runs ENABLE ROW LEVEL SECURITY;

-- 8) Procurements / supplier_payments / expenses / loans / sales / collections
CREATE TABLE IF NOT EXISTS public.procurements (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  batch_id UUID NOT NULL REFERENCES public.paddy_batches(id) ON DELETE CASCADE,
  supplier_id UUID NOT NULL REFERENCES public.suppliers(id),
  purchase_rate NUMERIC(12,2) NOT NULL,
  total_amount NUMERIC(14,2) NOT NULL,
  payment_mode payment_mode NOT NULL,
  due_date DATE,
  notes TEXT,
  created_by UUID REFERENCES auth.users(id),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
GRANT SELECT, INSERT, UPDATE, DELETE ON public.procurements TO authenticated;
GRANT ALL ON public.procurements TO service_role;
ALTER TABLE public.procurements ENABLE ROW LEVEL SECURITY;

CREATE TABLE IF NOT EXISTS public.supplier_payments (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  supplier_id UUID NOT NULL REFERENCES public.suppliers(id),
  payment_date DATE NOT NULL DEFAULT CURRENT_DATE,
  amount NUMERIC(14,2) NOT NULL,
  payment_mode payment_mode NOT NULL,
  reference TEXT,
  created_by UUID REFERENCES auth.users(id),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  batch_id uuid REFERENCES public.paddy_batches(id) ON DELETE SET NULL
);
GRANT SELECT, INSERT, UPDATE, DELETE ON public.supplier_payments TO authenticated;
GRANT ALL ON public.supplier_payments TO service_role;
ALTER TABLE public.supplier_payments ENABLE ROW LEVEL SECURITY;

CREATE TABLE IF NOT EXISTS public.expenses (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  expense_date DATE NOT NULL DEFAULT CURRENT_DATE,
  category expense_category NOT NULL,
  amount NUMERIC(14,2) NOT NULL,
  payment_mode payment_mode NOT NULL,
  notes TEXT,
  created_by UUID REFERENCES auth.users(id),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  party_id UUID REFERENCES public.parties(id) ON DELETE SET NULL
);
GRANT SELECT, INSERT, UPDATE, DELETE ON public.expenses TO authenticated;
GRANT ALL ON public.expenses TO service_role;
ALTER TABLE public.expenses ENABLE ROW LEVEL SECURITY;

CREATE TABLE IF NOT EXISTS public.loans (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  loan_date DATE NOT NULL DEFAULT CURRENT_DATE,
  party_type public.loan_party_type NOT NULL,
  party_id UUID REFERENCES public.parties(id) ON DELETE SET NULL,
  party_name TEXT NOT NULL,
  amount NUMERIC(14,2) NOT NULL,
  interest_rate NUMERIC(6,2) NOT NULL DEFAULT 0,
  payment_mode public.payment_mode NOT NULL,
  notes TEXT,
  created_by UUID REFERENCES auth.users(id),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
GRANT SELECT, INSERT, UPDATE, DELETE ON public.loans TO authenticated;
GRANT ALL ON public.loans TO service_role;
ALTER TABLE public.loans ENABLE ROW LEVEL SECURITY;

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

CREATE TABLE IF NOT EXISTS public.sales (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  sale_date DATE NOT NULL DEFAULT CURRENT_DATE,
  dispatch_type dispatch_type NOT NULL,
  customer_id UUID REFERENCES public.customers(id),
  agency_id UUID REFERENCES public.govt_agencies(id),
  product product_type NOT NULL,
  quantity_qtl NUMERIC(12,3) NOT NULL,
  rate NUMERIC(12,2) NOT NULL DEFAULT 0,
  total_amount NUMERIC(14,2) NOT NULL DEFAULT 0,
  truck_number TEXT,
  notes TEXT,
  created_by UUID REFERENCES auth.users(id),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  batch_id uuid REFERENCES public.paddy_batches(id) ON DELETE SET NULL,
  party_id uuid REFERENCES public.parties(id) ON DELETE SET NULL
);
GRANT SELECT, INSERT, UPDATE, DELETE ON public.sales TO authenticated;
GRANT ALL ON public.sales TO service_role;
ALTER TABLE public.sales ENABLE ROW LEVEL SECURITY;

CREATE TABLE IF NOT EXISTS public.collections (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  customer_id UUID REFERENCES public.customers(id),
  party_id UUID REFERENCES public.parties(id),
  receipt_date DATE NOT NULL DEFAULT CURRENT_DATE,
  amount NUMERIC(14,2) NOT NULL,
  payment_mode payment_mode NOT NULL,
  reference TEXT,
  collection_category collection_category NOT NULL DEFAULT 'rice_sale',
  created_by UUID REFERENCES auth.users(id),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  batch_id uuid REFERENCES public.paddy_batches(id) ON DELETE SET NULL
);
GRANT SELECT, INSERT, UPDATE, DELETE ON public.collections TO authenticated;
GRANT ALL ON public.collections TO service_role;
ALTER TABLE public.collections ENABLE ROW LEVEL SECURITY;

-- 9) Misc: batch audit log, rice_batches, paddy_production_issues, mill_settings
CREATE TABLE IF NOT EXISTS public.batch_audit_log (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  batch_id uuid REFERENCES public.paddy_batches(id) ON DELETE CASCADE,
  actor_id uuid,
  actor_email text,
  actor_roles text,
  action text NOT NULL,
  entity text NOT NULL,
  summary text,
  details jsonb,
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS batch_audit_log_batch_idx ON public.batch_audit_log(batch_id, created_at DESC);
GRANT SELECT ON public.batch_audit_log TO authenticated;
GRANT ALL ON public.batch_audit_log TO service_role;
ALTER TABLE public.batch_audit_log ENABLE ROW LEVEL SECURITY;

CREATE TABLE IF NOT EXISTS public.rice_batches (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  batch_number TEXT NOT NULL UNIQUE,
  quantity_qtl NUMERIC(12,3) NOT NULL,
  remaining_qtl NUMERIC(12,3) NOT NULL,
  grade TEXT,
  variety TEXT,
  status batch_status NOT NULL DEFAULT 'available',
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
GRANT SELECT, INSERT, UPDATE, DELETE ON public.rice_batches TO authenticated;
GRANT ALL ON public.rice_batches TO service_role;
ALTER TABLE public.rice_batches ENABLE ROW LEVEL SECURITY;
DROP TRIGGER IF EXISTS trg_rb_u ON public.rice_batches;
CREATE TRIGGER trg_rb_u BEFORE UPDATE ON public.rice_batches FOR EACH ROW EXECUTE FUNCTION public.touch_updated_at();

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

CREATE TABLE IF NOT EXISTS public.mill_settings (
  id INT PRIMARY KEY DEFAULT 1,
  opening_balances_set BOOLEAN NOT NULL DEFAULT false,
  opening_cash NUMERIC(14,2) NOT NULL DEFAULT 0,
  opening_bank NUMERIC(14,2) NOT NULL DEFAULT 0,
  set_at TIMESTAMPTZ,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  CONSTRAINT mill_settings_singleton CHECK (id = 1)
);
INSERT INTO public.mill_settings (id) VALUES (1) ON CONFLICT DO NOTHING;
GRANT SELECT, INSERT, UPDATE ON public.mill_settings TO authenticated;
GRANT ALL ON public.mill_settings TO service_role;
ALTER TABLE public.mill_settings ENABLE ROW LEVEL SECURITY;

-- 10) Indexes useful for performance
CREATE INDEX IF NOT EXISTS idx_paddy_batches_owner_party_id ON public.paddy_batches(owner_party_id);
CREATE INDEX IF NOT EXISTS idx_collections_category ON public.collections(collection_category);
CREATE INDEX IF NOT EXISTS idx_collections_party_id ON public.collections(party_id);
CREATE INDEX IF NOT EXISTS idx_sales_party_id ON public.sales(party_id);
CREATE INDEX IF NOT EXISTS idx_expenses_party_id ON public.expenses(party_id);

-- 11) Policies: minimal permissive defaults for initial setup
DO $$
DECLARE t text;
  tables text[] := ARRAY['paddy_batches','paddy_intakes','procurements','production_runs','sales','collections','customers','suppliers','supplier_payments','expenses','govt_agencies','govt_obligations','inventory','batch_audit_log','parties','loans','interest_calculations','paddy_production_issues'];
BEGIN
  FOREACH t IN ARRAY tables LOOP
    -- only operate on tables that actually exist to avoid regclass errors
    IF to_regclass(format('public.%s', t)) IS NOT NULL THEN
      IF NOT EXISTS (SELECT 1 FROM pg_policy WHERE polrelid = format('public.%s', t)::regclass) THEN
        EXECUTE format('CREATE POLICY %I ON public.%I FOR SELECT TO authenticated USING (true)', t||'_read_all', t);
        EXECUTE format('CREATE POLICY %I ON public.%I FOR ALL TO authenticated USING (true) WITH CHECK (true)', t||'_write_all', t);
      END IF;
    END IF;
  END LOOP;
END $$;

-- Done: this file creates essential types and base tables in a safe order.
-- Next: re-run the original combined_schema.sql (or run remaining migrations) to add triggers, views and advanced functions.
