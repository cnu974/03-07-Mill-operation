CREATE OR REPLACE FUNCTION public.batch_update_inv()
RETURNS TRIGGER LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  -- If the batch is stored or drying, inventory should reflect changes to its final net quantity.
  IF NEW.storage_choice <> 'direct_production' THEN
    UPDATE public.inventory
      SET quantity_qtl = quantity_qtl + (NEW.net_quantity_qtl - COALESCE(OLD.net_quantity_qtl, 0)),
          updated_at = now()
      WHERE product = 'paddy';
  ELSE
    -- If a batch moves into direct production, remove any previously added paddy stock.
    IF OLD.storage_choice IS NOT NULL AND OLD.storage_choice <> 'direct_production' THEN
      UPDATE public.inventory
        SET quantity_qtl = quantity_qtl - COALESCE(OLD.net_quantity_qtl, 0),
            updated_at = now()
        WHERE product = 'paddy';
    END IF;
  END IF;
  RETURN NEW;
END; $$;

DROP TRIGGER IF EXISTS trg_batch_upd ON public.paddy_batches;
CREATE TRIGGER trg_batch_upd AFTER UPDATE ON public.paddy_batches FOR EACH ROW EXECUTE FUNCTION public.batch_update_inv();
