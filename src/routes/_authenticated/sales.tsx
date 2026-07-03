import { createFileRoute } from "@tanstack/react-router";
import { useState, useMemo } from "react";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { supabase } from "@/integrations/supabase/client";
import { PageHeader } from "@/components/page-header";
import { Card } from "@/components/ui/card";
import { Input } from "@/components/ui/input";
import { Label } from "@/components/ui/label";
import { Button } from "@/components/ui/button";
import { Textarea } from "@/components/ui/textarea";
import { Select, SelectContent, SelectItem, SelectTrigger, SelectValue } from "@/components/ui/select";
import { Dialog, DialogContent, DialogHeader, DialogTitle, DialogFooter } from "@/components/ui/dialog";
import { Table, TableBody, TableCell, TableHead, TableHeader, TableRow } from "@/components/ui/table";
import { toast } from "sonner";
import { inr, qtl, fmtDate, fmtAmount } from "@/lib/format";
import { filterBySearch, sortByKey, SortDirection, paginate } from "@/lib/table-utils";
import { TableSortHeader } from "@/components/table-sort-header";
import { PaginationControls } from "@/components/pagination-controls";

export const Route = createFileRoute("/_authenticated/sales")({
  head: () => ({ meta: [{ title: "Sales & Dispatch — Rice Mill Ops" }] }),
  component: Sales,
});

const PRODUCTS = ["rice","bran","broken_rice","husk","paddy"] as const;
const PRODUCT_LABELS: Record<string,string> = { rice:"Rice", bran:"Bran", broken_rice:"Broken Rice", husk:"Husk", paddy:"Paddy" };

function Sales() {
  const qc = useQueryClient();
  const activeRole = typeof window !== "undefined" ? localStorage.getItem("mill.activeRole") : null;
  const canEditAmount = !activeRole || activeRole === "owner" || activeRole === "accounts";
  
  // New state for sales list sorting, searching and pagination
  const [salesSearch, setSalesSearch] = useState("");
  const [salesSortKey, setSalesSortKey] = useState<string | null>(null);
  const [salesSortDirection, setSalesSortDirection] = useState<SortDirection>(null);
  const [salesCurrentPage, setSalesCurrentPage] = useState(1);
  const [showAllSales, setShowAllSales] = useState(false);
  
  const [form, setForm] = useState({
    sale_date: new Date().toISOString().slice(0,10),
    dispatch_type: "sale" as "sale"|"government_return",
    party_id: "",
    govt_centre_id: "",
    product: "rice" as typeof PRODUCTS[number],
    truck_number: "",
    quantity: "",
    rate: "",
    amount: "",
    batch_id: "",
    notes: "",
  });

  const { data: batches } = useQuery({
    queryKey: ["batches-for-sale"],
    queryFn: async () => (await supabase
      .from("paddy_batches")
      .select("id, batch_number, owner_name, owner_type, variety, net_quantity_qtl, status, production_runs(rice_qtl, bran_qtl, broken_rice_qtl, husk_qtl), sales(product, quantity_qtl)")
      .order("created_at", { ascending: false })).data ?? [],
  });
  const { data: agencies } = useQuery({ queryKey: ["govt-agencies"], queryFn: async () => (await supabase.from("govt_agencies").select("*").order("name")).data ?? [] });
  const { data: parties } = useQuery({ queryKey: ["parties"], queryFn: async () => (await supabase.from("parties").select("*").order("name")).data ?? [] });
  const [customerSearch, setCustomerSearch] = useState("");
  const { data: allSales } = useQuery({ queryKey: ["all-sales"], queryFn: async () => (await supabase.from("sales").select("*, parties(name), customers(name), govt_agencies(name)").order("created_at",{ascending:false})).data ?? [] });
  
  // Keep recent sales as first 10 for quick display
  const recent = (allSales ?? []).slice(0, 10);

  const productKey = form.product === "broken_rice" ? "broken_rice_qtl" : `${form.product}_qtl`;
  const batchInfo = useMemo(() => {
    return (batches ?? []).map((b: any) => {
      const produced = (b.production_runs ?? []).reduce((s: number, r: any) => s + (+r[productKey] || 0), 0);
      const sold = (b.sales ?? []).filter((s: any) => s.product === form.product).reduce((s: number, r: any) => s + (+r.quantity_qtl || 0), 0);
      const available = form.product === "paddy"
        ? Math.max(0, (+b.net_quantity_qtl || 0) - sold)
        : Math.max(0, produced - sold);
      const processed = (b.production_runs ?? []).length > 0;
      return { ...b, produced, sold, available, processed };
    });
  }, [batches, productKey, form.product]);
  const selectedBatch = useMemo(() => batchInfo.find((b: any) => b.id === form.batch_id), [batchInfo, form.batch_id]);
  const computed = (+form.quantity || 0) * (+form.rate || 0);
  const total = form.amount !== "" ? +form.amount : computed;

  // Sales list filtering, sorting and pagination
  const salesToDisplay = showAllSales ? allSales : recent;
  const filteredSales = filterBySearch(salesToDisplay ?? [], {
    query: salesSearch,
    fields: ["parties.name", "customers.name", "govt_agencies.name", "sale_date", "product", "truck_number"]
  });
  const sortedSales = sortByKey(filteredSales, { key: salesSortKey, direction: salesSortDirection });
  const pageSize = 15;
  const { items: pageSales, total: totalSales, totalPages: totalSalesPages } = paginate(sortedSales, salesCurrentPage, pageSize);
  
  const handleSalesSort = (newKey: string) => {
    if (salesSortKey === newKey) {
      if (salesSortDirection === "asc") {
        setSalesSortDirection("desc");
      } else if (salesSortDirection === "desc") {
        setSalesSortDirection(null);
        setSalesSortKey(null);
      }
    } else {
      setSalesSortKey(newKey);
      setSalesSortDirection("asc");
    }
    setSalesCurrentPage(1);
  };

  const [showAddPartyDialog, setShowAddPartyDialog] = useState(false);
  const [newParty, setNewParty] = useState({ name: "", party_category: "customer" as "supplier"|"customer"|"service_provider"|"government"|"own" });

  const createParty = useMutation({
    mutationFn: async () => {
      if (!newParty.name.trim()) throw new Error("Party name required");
      const { error } = await supabase.from("parties").insert({
        name: newParty.name.trim(),
        party_category: newParty.party_category,
      } as any);
      if (error) throw error;
    },
    onSuccess: () => { toast.success("Party added"); qc.invalidateQueries(); setNewParty({ name: "", party_category: "customer" }); setShowAddPartyDialog(false); },
    onError: (e: any) => toast.error(e.message),
  });

  const create = useMutation({
    mutationFn: async () => {
      if (!form.batch_id) throw new Error("Select source batch");
      if (form.dispatch_type === "government_return" && !form.govt_centre_id) throw new Error("Select government centre");
      const q = +form.quantity;
      if (!q || q <= 0) throw new Error("Quantity must be positive");
      if (selectedBatch && q > selectedBatch.available + 1e-6) {
        throw new Error(`Only ${qtl(selectedBatch.available, 3)} available in batch ${selectedBatch.batch_number}`);
      }

      let customerId: string | null = null;
      let customerPartyId: string | null = null;
      if (form.dispatch_type === "sale") {
        if (!form.party_id) throw new Error("Select customer party");
        customerPartyId = form.party_id;
        const party = parties?.find((p: any) => p.id === form.party_id);
        if (!party) throw new Error("Selected party not found");

        const { data: existingCustomer, error: customerLookupError } = await supabase
          .from("customers")
          .select("id")
          .eq("name", party.name)
          .limit(1)
          .maybeSingle();
        if (customerLookupError) throw customerLookupError;

        if (existingCustomer) {
          customerId = existingCustomer.id;
        } else {
          const { data: newCustomer, error: createCustomerError } = await supabase
            .from("customers")
            .insert({ name: party.name, outstanding: 0 })
            .select("id")
            .single();
          if (createCustomerError) throw createCustomerError;
          customerId = newCustomer.id;
        }
      }

      const { error } = await supabase.from("sales").insert({
        sale_date: form.sale_date,
        dispatch_type: form.dispatch_type,
        customer_id: customerId,
        party_id: customerPartyId,
        agency_id: form.dispatch_type === "government_return" ? (form.govt_centre_id || null) : null,
        product: form.product,
        truck_number: form.truck_number || null,
        quantity_qtl: q,
        rate: form.dispatch_type === "sale" ? (+form.rate || 0) : 0,
        total_amount: form.dispatch_type === "sale" ? total : 0,
        batch_id: form.batch_id || null,
        notes: form.notes || null,
      } as any);
      if (error) throw error;
    },
    onSuccess: () => {
      toast.success(form.dispatch_type === "sale" ? "Sale recorded" : "Government return recorded");
      qc.invalidateQueries();
      setForm({ ...form, party_id: "", govt_centre_id: "", truck_number: "", quantity: "", rate: "", amount: "", batch_id: "", notes: "" });
    },
    onError: (e: any) => toast.error(e.message),
  });

  return (
    <div className="max-w-6xl mx-auto">
      <PageHeader title="Sales & Dispatch" description="Sell finished products or return rice to government agencies. Inventory auto-reduces." />
      <div className="grid lg:grid-cols-3 gap-6">
        <Card className="lg:col-span-2 p-6">
          <form onSubmit={(e)=>{e.preventDefault(); create.mutate();}} className="grid sm:grid-cols-2 gap-4">
            <div className="space-y-2"><Label>Date</Label><Input type="date" value={form.sale_date} onChange={(e)=>setForm({...form, sale_date: e.target.value})}/></div>
            <div className="space-y-2">
              <Label>Dispatch Type</Label>
              <Select value={form.dispatch_type} onValueChange={(v: any)=>setForm({...form, dispatch_type: v, product: v === "government_return" ? "rice" : form.product, batch_id: "", govt_centre_id: v === "sale" ? "" : form.govt_centre_id, party_id: v === "government_return" ? "" : form.party_id})}>
                <SelectTrigger><SelectValue/></SelectTrigger>
                <SelectContent>
                  <SelectItem value="sale">Sale (Private)</SelectItem>
                  <SelectItem value="government_return">Government Return</SelectItem>
                </SelectContent>
              </Select>
            </div>
            {form.dispatch_type === "sale" ? (
              <>
                <div className="space-y-2">
                  <Label>Customer Party</Label>
                  <Select value={form.party_id} onValueChange={(v: any)=>setForm({...form, party_id: v})}>
                    <SelectTrigger><SelectValue placeholder="Select customer party"/></SelectTrigger>
                    <SelectContent>
                      <div className="px-2 pb-2">
                        <Input
                          autoFocus
                          placeholder="Search customer parties..."
                          value={customerSearch}
                          onChange={(e) => setCustomerSearch(e.target.value)}
                          className="w-full"
                        />
                      </div>
                      {(parties ?? []).filter((p: any) => p.party_category !== "government" && (
                        p.name.toLowerCase().includes(customerSearch.toLowerCase()) ||
                        p.party_category.toLowerCase().includes(customerSearch.toLowerCase())
                      )).map((p: any) => <SelectItem key={p.id} value={p.id}>{p.name}</SelectItem>)}
                    </SelectContent>
                  </Select>
                  <div className="text-xs text-muted-foreground">Choose a registered customer party.</div>
                </div>
              </>
            ) : (
              <div className="space-y-2 sm:col-span-2">
                <Label>Government Centre</Label>
                <Select value={form.govt_centre_id} onValueChange={(v)=>setForm({...form, govt_centre_id: v})}>
                  <SelectTrigger><SelectValue placeholder="Select government centre"/></SelectTrigger>
                  <SelectContent>{(agencies ?? []).filter((a: any) => a.name?.startsWith("Rice - ")).map((a: any) => <SelectItem key={a.id} value={a.id}>{a.name.replace(/^Rice - /, "")}</SelectItem>)}</SelectContent>
                </Select>
              </div>
            )}
            <div className="space-y-2">
              <Label>Product</Label>
              {form.dispatch_type === "government_return" ? (
                <div className="rounded-md border border-input bg-muted/50 px-3 py-2 text-sm">Rice</div>
              ) : (
                <Select value={form.product} onValueChange={(v: any)=>setForm({...form, product: v, batch_id: ""})}>
                  <SelectTrigger><SelectValue/></SelectTrigger>
                  <SelectContent>{PRODUCTS.map(p => <SelectItem key={p} value={p}>{PRODUCT_LABELS[p]}</SelectItem>)}</SelectContent>
                </Select>
              )}
            </div>
            <div className="space-y-2"><Label>Truck Number</Label><Input value={form.truck_number} onChange={(e)=>setForm({...form, truck_number: e.target.value})}/></div>
            <div className="space-y-2 sm:col-span-2">
              <Label>Source Batch</Label>
              <Select value={form.batch_id} onValueChange={(v)=>setForm({...form, batch_id: v})}>
                <SelectTrigger><SelectValue placeholder="Select the batch this dispatch comes from"/></SelectTrigger>
                <SelectContent>
                  {batchInfo.filter((b: any) => b.processed && b.available > 0).map((b: any) => (
                    <SelectItem key={b.id} value={b.id}>
                      {b.batch_number} · {b.owner_name} · {b.variety || "—"} · {qtl(b.available, 3)} {PRODUCT_LABELS[form.product]} avail
                    </SelectItem>
                  ))}
                </SelectContent>
              </Select>
              {selectedBatch && (
                <div className="rounded-md border bg-muted/40 p-3 text-xs space-y-1">
                  <div className="flex justify-between"><span className="text-muted-foreground">Batch</span><span className="font-mono">{selectedBatch.batch_number}</span></div>
                  <div className="flex justify-between"><span className="text-muted-foreground">Owner</span><span>{selectedBatch.owner_name} ({selectedBatch.owner_type})</span></div>
                  <div className="flex justify-between"><span className="text-muted-foreground">Paddy variety</span><span>{selectedBatch.variety || "—"}</span></div>
                  <div className="flex justify-between"><span className="text-muted-foreground">Paddy intake</span><span className="font-mono">{qtl(selectedBatch.net_quantity_qtl, 3)}</span></div>
                  <div className="flex justify-between"><span className="text-muted-foreground">{PRODUCT_LABELS[form.product]} produced</span><span className="font-mono">{qtl(selectedBatch.produced, 3)}</span></div>
                  <div className="flex justify-between"><span className="text-muted-foreground">Already sold</span><span className="font-mono">{qtl(selectedBatch.sold, 3)}</span></div>
                  <div className="flex justify-between font-medium"><span>Available now</span><span className="font-mono">{qtl(selectedBatch.available, 3)}</span></div>
                </div>
              )}
            </div>
            <div className="space-y-2 sm:col-span-2"><Label>Quantity (qtl) {selectedBatch && <span className="text-xs text-muted-foreground">— up to {qtl(selectedBatch.available, 3)}</span>}</Label><Input type="number" step="0.001" value={form.quantity} onChange={(e)=>setForm({...form, quantity: e.target.value})} required/></div>
            {form.dispatch_type === "sale" && canEditAmount && <>
              <div className="space-y-2"><Label>Rate (₹/qtl)</Label><Input type="number" step="0.01" value={form.rate} onChange={(e)=>setForm({...form, rate: e.target.value})}/></div>
              <div className="space-y-2">
                <Label>Amount {form.amount === "" && <span className="text-xs text-muted-foreground">(auto {inr(computed)})</span>}</Label>
                <Input type="number" step="0.01" value={form.amount} onChange={(e)=>setForm({...form, amount: e.target.value})} placeholder={computed ? fmtAmount(computed, 2) : ""}/>
              </div>
            </>}
            <div className="space-y-2 sm:col-span-2"><Label>Notes</Label><Textarea value={form.notes} onChange={(e)=>setForm({...form, notes: e.target.value})}/></div>
            <div className="sm:col-span-2"><Button type="submit" size="lg" className="w-full" disabled={create.isPending}>{create.isPending ? "Saving..." : (form.dispatch_type === "sale" ? "Record Sale" : "Record Govt Return")}</Button></div>
          </form>
        </Card>
        <Card className="p-5 h-fit">
          <Button variant="outline" size="sm" className="w-full" onClick={() => setShowAddPartyDialog(true)}>+ Add Customer Party</Button>
        </Card>
        <Card className="p-5 h-fit">
          <h3 className="font-semibold mb-3">Dispatches {showAllSales && `(${totalSales})`}</h3>
          {showAllSales && (
            <Input 
              placeholder="Search party / date / product" 
              value={salesSearch} 
              onChange={(e) => {
                setSalesSearch(e.target.value);
                setSalesCurrentPage(1);
              }}
              className="mb-3"
            />
          )}
          <Table>
            <TableHeader><TableRow>
              <TableHead>
                {showAllSales && (
                  <TableSortHeader 
                    label="Party" 
                    sortKey="parties.name"
                    currentSort={{ key: salesSortKey, direction: salesSortDirection }}
                    onSort={handleSalesSort}
                  />
                ) || "Party"}
              </TableHead>
              <TableHead className="text-right">
                {showAllSales && (
                  <TableSortHeader 
                    label="Qty" 
                    sortKey="quantity_qtl"
                    currentSort={{ key: salesSortKey, direction: salesSortDirection }}
                    onSort={handleSalesSort}
                  />
                ) || "Qty"}
              </TableHead>
              <TableHead className="text-right">
                {showAllSales && (
                  <TableSortHeader 
                    label="₹" 
                    sortKey="total_amount"
                    currentSort={{ key: salesSortKey, direction: salesSortDirection }}
                    onSort={handleSalesSort}
                  />
                ) || "₹"}
              </TableHead>
            </TableRow></TableHeader>
            <TableBody>
              {(pageSales ?? []).map((s: any) => (
                <TableRow key={s.id}>
                  <TableCell className="text-xs">
                    <div className="font-medium truncate">{s.parties?.name || s.customers?.name || (s.govt_agencies?.name ? s.govt_agencies.name.replace(/^Rice - /, "") : undefined) || "—"}</div>
                    <div className="text-muted-foreground">{fmtDate(s.sale_date)} · {PRODUCT_LABELS[s.product]}</div>
                  </TableCell>
                  <TableCell className="text-right font-mono tabular-nums text-xs">{qtl(s.quantity_qtl)}</TableCell>
                  <TableCell className="text-right font-mono tabular-nums text-xs">{s.dispatch_type === "sale" ? inr(s.total_amount) : "—"}</TableCell>
                </TableRow>
              ))}
              {(pageSales ?? []).length === 0 && <TableRow><TableCell colSpan={3} className="text-center text-sm text-muted-foreground">No dispatches yet</TableCell></TableRow>}
            </TableBody>
          </Table>
          {showAllSales && totalSalesPages > 1 && (
            <PaginationControls
              currentPage={salesCurrentPage}
              totalPages={totalSalesPages}
              total={totalSales}
              itemsPerPage={pageSize}
              onPageChange={setSalesCurrentPage}
            />
          )}
          {!showAllSales && (allSales?.length ?? 0) > 10 && (
            <Button 
              variant="outline" 
              className="w-full mt-3"
              onClick={() => {
                setShowAllSales(true);
                setSalesCurrentPage(1);
              }}
            >
              Show All Transactions ({(allSales?.length ?? 0)} total)
            </Button>
          )}
        </Card>
      </div>
      <Dialog open={showAddPartyDialog} onOpenChange={setShowAddPartyDialog}>
        <DialogContent>
          <DialogHeader><DialogTitle>Add New Party</DialogTitle></DialogHeader>
          <div className="space-y-3">
            <div className="space-y-2">
              <Label>Party Name</Label>
              <Input value={newParty.name} onChange={(e)=>setNewParty({...newParty, name: e.target.value})} placeholder="Enter party name" />
            </div>
            <div className="space-y-2">
              <Label>Party Category</Label>
              <Select value={newParty.party_category} onValueChange={(v: any)=>setNewParty({...newParty, party_category: v})}>
                <SelectTrigger><SelectValue/></SelectTrigger>
                <SelectContent>
                  <SelectItem value="supplier">Supplier</SelectItem>
                  <SelectItem value="customer">Customer</SelectItem>
                  <SelectItem value="service_provider">Service Provider</SelectItem>
                  <SelectItem value="government">Government</SelectItem>
                  <SelectItem value="own">Own</SelectItem>
                </SelectContent>
              </Select>
            </div>
          </div>
          <DialogFooter>
            <Button onClick={() => setShowAddPartyDialog(false)} variant="outline">Cancel</Button>
            <Button onClick={() => createParty.mutate()} disabled={createParty.isPending}>{createParty.isPending ? "Adding..." : "Add Party"}</Button>
          </DialogFooter>
        </DialogContent>
      </Dialog>
    </div>
  );
}
