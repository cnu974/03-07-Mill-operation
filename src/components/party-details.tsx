import { useEffect, useMemo, useState } from "react";
import { useNavigate, Link } from "@tanstack/react-router";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { toast } from "sonner";
import { supabase } from "@/integrations/supabase/client";
import { Card } from "@/components/ui/card";
import { Input } from "@/components/ui/input";
import { Label } from "@/components/ui/label";
import { Button } from "@/components/ui/button";
import { Select, SelectContent, SelectItem, SelectTrigger, SelectValue } from "@/components/ui/select";
import { Table, TableBody, TableCell, TableHead, TableHeader, TableRow } from "@/components/ui/table";
import { Badge } from "@/components/ui/badge";
import { Dialog, DialogContent, DialogFooter, DialogHeader, DialogTitle } from "@/components/ui/dialog";
import { qtl, fmtDate, inr, pct } from "@/lib/format";
import { filterBySearch, sortByKey, SortDirection, paginate } from "@/lib/table-utils";
import { TableSortHeader } from "@/components/table-sort-header";
import { Building2, Users, Zap, Package, TrendingUp, DollarSign, FileText, Package2, Banknote, Edit2, History } from "lucide-react";

const PARTY_CATS = ["supplier","customer","service_provider","government","own"] as const;
const PARTY_CAT_LABEL: Record<string,string> = {
  supplier: "Supplier",
  customer: "Customer",
  service_provider: "Service Provider",
  government: "Government",
  own: "Own",
};
const PARTY_CAT_COLOR: Record<string, string> = {
  supplier: "bg-muted/50 text-muted-foreground border-border",
  customer: "bg-muted/50 text-muted-foreground border-border",
  service_provider: "bg-muted/50 text-muted-foreground border-border",
  government: "bg-muted/50 text-muted-foreground border-border",
  own: "bg-muted/50 text-muted-foreground border-border",
};
const PARTY_CAT_ICON: Record<string, any> = {
  supplier: Building2,
  customer: Users,
  service_provider: Zap,
  government: FileText,
  own: Package,
};

const EXPENSE_CATS = ["labour","diesel","electricity","repairs","transport","packing","miscellaneous"] as const;
const EXPENSE_CAT_LABEL: Record<string,string> = {
  labour: "Labour",
  diesel: "Diesel",
  electricity: "Electricity",
  repairs: "Repairs",
  transport: "Transport",
  packing: "Packing",
  miscellaneous: "Miscellaneous",
};

const COLLECTION_CATS = ["rice_sale","byproduct_sale","advance_received","refund_settlement","loan_repayment","other"] as const;
const COLLECTION_CAT_LABEL: Record<string,string> = {
  rice_sale: "Rice Sale",
  byproduct_sale: "By-product Sale",
  advance_received: "Advance Received",
  refund_settlement: "Refund Settlement",
  loan_repayment: "Loan Repayment",
  other: "Other",
};

export function PartyDetailsPanel() {
  const qc = useQueryClient();
  const [search, setSearch] = useState("");
  const [sortKey, setSortKey] = useState<string | null>(null);
  const [sortDirection, setSortDirection] = useState<SortDirection>(null);
  const [selectedPartyId, setSelectedPartyId] = useState<string | null>(null);
  const [showAddPartyDialog, setShowAddPartyDialog] = useState(false);
  const [showEditPartyDialog, setShowEditPartyDialog] = useState(false);
  const [showAuditTimeline, setShowAuditTimeline] = useState(false);
  const [showBatchDialog, setShowBatchDialog] = useState(false);
  const [selectedBatch, setSelectedBatch] = useState<any | null>(null);
  const [batchDetails, setBatchDetails] = useState<any>({ sales: [] });
  const [editingRecord, setEditingRecord] = useState<any>(null);
  const [editingRecordType, setEditingRecordType] = useState<string | null>(null);
  const [showEditDialog, setShowEditDialog] = useState(false);
  const [newParty, setNewParty] = useState({
    name: "",
    party_category: "customer" as typeof PARTY_CATS[number],
    default_expense_category: "labour" as typeof EXPENSE_CATS[number],
    default_collection_category: "rice_sale" as typeof COLLECTION_CATS[number],
  });
  const [editPartyDefaults, setEditPartyDefaults] = useState({
    party_category: "customer",
    default_expense_category: "labour",
    default_collection_category: "rice_sale",
  });

  const { data: parties = [] } = useQuery({
    queryKey: ["parties"],
    queryFn: async () => (await supabase.from("parties").select("id, name, party_category, default_expense_category, default_collection_category, created_at, updated_at").order("name")).data ?? [],
  });

  // Do not auto-select a party on load. Require the user to click a party.

  const selectedParty = useMemo(() => parties.find((p: any) => p.id === selectedPartyId) ?? null, [parties, selectedPartyId]);

  // Fetch audit timeline
  // Build combined timeline entries from party and its related records
  

  const openBatchDialog = async (batch: any) => {
    setSelectedBatch(batch);
    setShowBatchDialog(true);
    // fetch sales associated with this batch
    try {
      const { data } = await supabase.from("sales").select("id, sale_date, product, quantity_qtl, total_amount, truck_number, created_by").eq("paddy_batch_id", batch.id).order("sale_date", { ascending: false });
      setBatchDetails({ sales: data ?? [] });
    } catch (e) {
      setBatchDetails({ sales: [] });
    }
  };

  const createParty = useMutation({
    mutationFn: async () => {
      if (!newParty.name.trim()) throw new Error("Party name required");
      const { error } = await supabase.from("parties").insert({
        name: newParty.name.trim(),
        party_category: newParty.party_category,
        default_expense_category: newParty.default_expense_category,
        default_collection_category: newParty.default_collection_category,
      });
      if (error) throw error;
    },
    onSuccess: () => {
      toast.success("Party added");
      qc.invalidateQueries({ queryKey: ["parties"] });
      setNewParty({
        name: "",
        party_category: "customer",
        default_expense_category: "labour",
        default_collection_category: "rice_sale",
      });
      setShowAddPartyDialog(false);
    },
    onError: (e: any) => toast.error(e.message),
  });

  // Update party defaults (category and default collection/expense categories)
  const updatePartyDefaults = useMutation({
    mutationFn: async () => {
      if (!selectedPartyId) throw new Error("No party selected");
      const { party_category, default_expense_category, default_collection_category } = editPartyDefaults;
      const { error } = await supabase
        .from("parties")
        .update({ party_category, default_expense_category, default_collection_category })
        .eq("id", selectedPartyId);
      if (error) throw error;
    },
    onSuccess: () => {
      toast.success("Party defaults updated");
      qc.invalidateQueries({ queryKey: ["parties"] });
      setShowEditPartyDialog(false);
    },
    onError: (e: any) => toast.error(e.message),
  });

  // Update transaction record (expense, collection, sale, loan)
  const RECORD_TABLE: Record<string, string> = {
    expense: "expenses",
    collection: "collections",
    sale: "sales",
    loan: "loans",
    batch: "paddy_batches",
  };

  const getUpdatePayload = (type: string, record: any) => {
    if (type === "expense") {
      return {
        expense_date: record.expense_date,
        category: record.category,
        amount: record.amount,
        payment_mode: record.payment_mode,
        notes: record.notes,
      };
    }

    if (type === "collection") {
      return {
        receipt_date: record.receipt_date,
        amount: record.amount,
        payment_mode: record.payment_mode,
        reference: record.reference,
        notes: record.notes,
      };
    }

    if (type === "sale") {
      return {
        sale_date: record.sale_date,
        quantity_qtl: record.quantity_qtl,
        total_amount: record.total_amount,
        truck_number: record.truck_number,
        notes: record.notes,
      };
    }

    if (type === "loan") {
      return {
        loan_date: record.loan_date,
        amount: record.amount,
        interest_rate: record.interest_rate,
        payment_mode: record.payment_mode,
        notes: record.notes,
      };
    }

    if (type === "batch") {
      return {
        batch_number: record.batch_number,
        owner_type: record.owner_type,
        variety: record.variety,
        net_quantity_qtl: record.net_quantity_qtl,
        owner_name: record.owner_name,
      };
    }

    throw new Error("Invalid record type");
  };

  const updateRecord = useMutation({
    mutationFn: async () => {
      if (!editingRecord || !editingRecordType) throw new Error("No record selected");
      const tableName = RECORD_TABLE[editingRecordType];
      if (!tableName) throw new Error("Invalid record type");
      const updatePayload = getUpdatePayload(editingRecordType, editingRecord);
      const { error } = await supabase
        .from(tableName)
        .update(updatePayload)
        .eq("id", editingRecord.id);
      if (error) throw error;
    },
    onSuccess: () => {
      toast.success(`${editingRecordType} updated successfully`);
      qc.invalidateQueries({ queryKey: ["party-details", selectedPartyId] });
      qc.invalidateQueries({ queryKey: ["party-audit"], exact: false });
      setShowEditDialog(false);
      setEditingRecord(null);
      setEditingRecordType(null);
    },
    onError: (e: any) => toast.error(e.message),
  });

  const { data: details = { expenses: [], collections: [], loans: [], sales: [], batches: [], profiles: [] }, isLoading: detailsLoading } = useQuery({
    queryKey: ["party-details", selectedPartyId],
    enabled: !!selectedPartyId,
    queryFn: async () => {
      const [expensesResp, collectionsResp, loansResp, salesResp, batchesResp] = await Promise.all([
        supabase.from("expenses").select("id, expense_date, amount, payment_mode, category, notes, created_by").eq("party_id", selectedPartyId).order("expense_date", { ascending: false }),
        supabase.from("collections").select("id, receipt_date, amount, payment_mode, reference, notes, created_by").eq("party_id", selectedPartyId).order("receipt_date", { ascending: false }),
        supabase.from("loans").select("id, loan_date, party_type, amount, interest_rate, payment_mode, notes, created_by").eq("party_id", selectedPartyId).order("loan_date", { ascending: false }),
        supabase.from("sales").select("id, sale_date, dispatch_type, product, quantity_qtl, total_amount, truck_number, notes, created_by, paddy_batches(batch_number)").eq("party_id", selectedPartyId).order("sale_date", { ascending: false }),
        supabase.from("paddy_batches").select("id, batch_number, owner_type, variety, net_quantity_qtl, owner_name, created_at, updated_at, owner_party_id").eq("owner_party_id", selectedPartyId).order("created_at", { ascending: false }),
      ]);

      const records = [
        ...(expensesResp.data ?? []),
        ...(collectionsResp.data ?? []),
        ...(loansResp.data ?? []),
        ...(salesResp.data ?? []),
      ];
      const userIds = Array.from(new Set(records.map((record: any) => record.created_by).filter(Boolean)));
      const profiles = userIds.length > 0
        ? (await supabase.from("profiles").select("id, email, full_name").in("id", userIds)).data ?? []
        : [];

      return {
        expenses: expensesResp.data ?? [],
        collections: collectionsResp.data ?? [],
        loans: loansResp.data ?? [],
        sales: salesResp.data ?? [],
        batches: batchesResp.data ?? [],
        profiles,
      };
    },
  });

  const auditRecordIds = useMemo(() => {
    if (!selectedPartyId) return [];
    const ids = new Set<string>();
    ids.add(selectedPartyId);
    (details.expenses || []).forEach((r: any) => r.id && ids.add(r.id));
    (details.collections || []).forEach((r: any) => r.id && ids.add(r.id));
    (details.loans || []).forEach((r: any) => r.id && ids.add(r.id));
    (details.sales || []).forEach((r: any) => r.id && ids.add(r.id));
    return Array.from(ids);
  }, [selectedPartyId, details]);

  const { data: auditLog = [] } = useQuery({
    queryKey: ["party-audit", selectedPartyId, auditRecordIds.join(",")],
    enabled: !!selectedPartyId && !detailsLoading,
    queryFn: async () => {
      if (!selectedPartyId) return [];
      if (auditRecordIds.length === 0) return [];
      const { data } = await supabase
        .from("transaction_audit_log")
        .select("*")
        .in("record_id", auditRecordIds)
        .order("created_at", { ascending: false });
      return data ?? [];
    },
  });

  const filteredParties = filterBySearch(parties, {
    query: search,
    fields: ["name", "party_category", "default_expense_category"],
  });
  
  // Build combined timeline entries from party and its related records
  const timelineEntries = useMemo(() => {
    if (!selectedParty) return [];
    const entries: any[] = [];

    // Party created/updated
    if (selectedParty.created_at) entries.push({
      id: `party-created-${selectedParty.id}`,
      type: "party_created",
      date: selectedParty.created_at,
      summary: `Party added: ${selectedParty.name}`,
      details: selectedParty,
    });
    if (selectedParty.updated_at) entries.push({
      id: `party-updated-${selectedParty.id}`,
      type: "party_updated",
      date: selectedParty.updated_at,
      summary: `Party updated`,
      details: selectedParty,
    });

    // Batches
    (details.batches || []).forEach((b: any) => entries.push({
      id: `batch-${b.id}`,
      type: "batch",
      date: b.created_at || b.updated_at,
      summary: `Batch ${b.batch_number} (${b.owner_type})`,
      details: b,
    }));

    // Sales
    (details.sales || []).forEach((s: any) => entries.push({
      id: `sale-${s.id}`,
      type: "sale",
      date: s.sale_date,
      summary: `Sale ${s.product} · ${qtl(s.quantity_qtl)} Qtl · ${inr(s.total_amount)}`,
      details: s,
    }));

    // Collections (payments received)
    (details.collections || []).forEach((c: any) => entries.push({
      id: `collection-${c.id}`,
      type: "collection",
      date: c.receipt_date,
      summary: `Collection ${inr(c.amount)} (${c.payment_mode})`,
      details: c,
    }));

    // Expenses (payments made)
    (details.expenses || []).forEach((e: any) => entries.push({
      id: `expense-${e.id}`,
      type: "expense",
      date: e.expense_date,
      summary: `Expense ${e.category} · ${inr(e.amount)}`,
      details: e,
    }));

    // Loans
    (details.loans || []).forEach((l: any) => entries.push({
      id: `loan-${l.id}`,
      type: "loan",
      date: l.loan_date,
      summary: `Loan ${inr(l.amount)} @ ${pct(l.interest_rate)}`,
      details: l,
    }));

    // Audit entries
    (auditLog || []).forEach((a: any) => entries.push({
      id: `audit-${a.id}`,
      type: "audit",
      date: a.created_at,
      summary: buildAuditSummary(a),
      details: a,
    }));

    // Sort descending by date
    return entries
      .filter((e) => e.date)
      .sort((a, b) => new Date(b.date).getTime() - new Date(a.date).getTime());
  }, [selectedParty, details, auditLog]);

  const navigate = useNavigate();
  const sortedParties = sortByKey(filteredParties, { key: sortKey, direction: sortDirection });
  const pageSize = 15;
  const { items: pageParties, total, totalPages } = paginate(sortedParties, 1, pageSize);

  const handleSort = (newKey: string) => {
    if (sortKey === newKey) {
      if (sortDirection === "asc") {
        setSortDirection("desc");
      } else if (sortDirection === "desc") {
        setSortDirection(null);
        setSortKey(null);
      }
    } else {
      setSortKey(newKey);
      setSortDirection("asc");
    }
  };

  const getRecordedBy = (userId?: string | null) => {
    if (!userId) return "—";
    const profile = details.profiles.find((profile: any) => profile.id === userId);
    return profile ? (profile.full_name || profile.email || profile.id) : userId;
  };

  const buildAuditSummary = (audit: any) => {
    if (!audit) return "";
    if (audit.action === "updated" && audit.old_values && audit.new_values) {
      const ignoredKeys = ["updated_at", "created_at", "actor_id", "actor_email", "actor_roles"];
      const changes = Object.keys(audit.new_values)
        .filter((key) => !ignoredKeys.includes(key))
        .filter((key) => JSON.stringify(audit.old_values?.[key]) !== JSON.stringify(audit.new_values?.[key]));

      if (changes.length > 0) {
        return `Updated ${audit.entity}: ${changes
          .map((key) => {
            const oldValue = audit.old_values?.[key] ?? "—";
            const newValue = audit.new_values?.[key] ?? "—";
            return `${key.replace(/_/g, " ")} ${oldValue} → ${newValue}`;
          })
          .join(", ")}`;
      }
    }

    return audit.summary || `${audit.action} ${audit.entity}`;
  };

  return (
    <div className="grid lg:grid-cols-[420px_minmax(0,1fr)] gap-6">
      <Card className="p-4 h-fit sticky top-0">
        <div className="flex items-center justify-between mb-4 gap-2">
          <div>
            <div className="text-base font-bold">Parties</div>
            <div className="text-xs text-muted-foreground">Manage all parties</div>
          </div>
          <Button size="sm" onClick={() => setShowAddPartyDialog(true)} className="gap-2">
            <span>+</span> Add
          </Button>
        </div>
        <Input
          placeholder="Search parties..."
          value={search}
          onChange={(e) => setSearch(e.target.value)}
          className="mb-4 h-9"
        />
        <div className="space-y-2 max-h-[calc(100vh-300px)] overflow-y-auto">
          {(pageParties ?? []).length === 0 ? (
            <div className="text-center text-sm text-muted-foreground py-12">No parties found</div>
          ) : (
            pageParties.map((party: any) => {
              const isSelected = party.id === selectedPartyId;
              const Icon = PARTY_CAT_ICON[party.party_category] || Building2;
              const baseClasses = "w-full p-3 rounded-lg text-left transition-all border";
              const selectedClasses = isSelected
                ? `${PARTY_CAT_COLOR[party.party_category]} border-current`
                : "bg-muted/50 border-transparent hover:bg-muted hover:border-border";
              return (
                <button
                  key={party.id}
                  onClick={() => setSelectedPartyId(party.id)}
                  className={`${baseClasses.replace('p-3','p-2')} ${selectedClasses}`}
                >
                  <div className="flex items-center gap-2">
                    <Icon className="w-4 h-4 flex-shrink-0" />
                    <div className="flex-1 min-w-0">
                      <div className="font-medium text-sm truncate">{party.name}</div>
                    </div>
                  </div>
                </button>
              );
            })
          )}
        </div>
        {totalPages > 1 && (
          <div className="mt-4 pt-4 border-t text-xs text-muted-foreground">
            Showing {pageParties.length} of {parties.length} parties
          </div>
        )}
      </Card>

      <Dialog open={showAddPartyDialog} onOpenChange={setShowAddPartyDialog}>
        <DialogContent>
          <DialogHeader>
            <DialogTitle>Add New Party</DialogTitle>
          </DialogHeader>
          <div className="space-y-4 py-2">
            <div className="space-y-2">
              <Label>Party Name</Label>
              <Input value={newParty.name} onChange={(e) => setNewParty({ ...newParty, name: e.target.value })} placeholder="Enter party name" />
            </div>
            <div className="grid sm:grid-cols-2 gap-4">
              <div className="space-y-2">
                <Label>Party Category</Label>
                <Select value={newParty.party_category} onValueChange={(v: any) => setNewParty({ ...newParty, party_category: v })}>
                  <SelectTrigger><SelectValue /></SelectTrigger>
                  <SelectContent>
                    {PARTY_CATS.map((c) => <SelectItem key={c} value={c}>{PARTY_CAT_LABEL[c]}</SelectItem>)}
                  </SelectContent>
                </Select>
              </div>
              <div className="space-y-2">
                <Label>Default Expense Category</Label>
                <Select value={newParty.default_expense_category} onValueChange={(v: any) => setNewParty({ ...newParty, default_expense_category: v })}>
                  <SelectTrigger><SelectValue /></SelectTrigger>
                  <SelectContent>
                    {EXPENSE_CATS.map((c) => <SelectItem key={c} value={c}>{EXPENSE_CAT_LABEL[c]}</SelectItem>)}
                  </SelectContent>
                </Select>
              </div>
              <div className="space-y-2 sm:col-span-2">
                <Label>Default Collection Category</Label>
                <Select value={newParty.default_collection_category} onValueChange={(v: any) => setNewParty({ ...newParty, default_collection_category: v })}>
                  <SelectTrigger><SelectValue /></SelectTrigger>
                  <SelectContent>
                    {COLLECTION_CATS.map((c) => <SelectItem key={c} value={c}>{COLLECTION_CAT_LABEL[c]}</SelectItem>)}
                  </SelectContent>
                </Select>
              </div>
            </div>
          </div>
          <DialogFooter>
            <Button variant="outline" onClick={() => setShowAddPartyDialog(false)}>Cancel</Button>
            <Button onClick={() => createParty.mutate()} disabled={createParty.isPending}>{createParty.isPending ? "Adding..." : "Add Party"}</Button>
          </DialogFooter>
        </DialogContent>
      </Dialog>

      <Dialog open={showEditPartyDialog} onOpenChange={setShowEditPartyDialog}>
        <DialogContent>
          <DialogHeader>
            <DialogTitle>Edit Party Defaults</DialogTitle>
          </DialogHeader>
          <div className="space-y-4 py-2">
            <div className="grid sm:grid-cols-2 gap-4">
              <div className="space-y-2">
                <Label>Party Category</Label>
                <Select value={editPartyDefaults.party_category} onValueChange={(v: any) => setEditPartyDefaults({ ...editPartyDefaults, party_category: v })}>
                  <SelectTrigger><SelectValue /></SelectTrigger>
                  <SelectContent>
                    {PARTY_CATS.map((c) => <SelectItem key={c} value={c}>{PARTY_CAT_LABEL[c]}</SelectItem>)}
                  </SelectContent>
                </Select>
              </div>
              <div className="space-y-2">
                <Label>Default Expense Category</Label>
                <Select value={editPartyDefaults.default_expense_category} onValueChange={(v: any) => setEditPartyDefaults({ ...editPartyDefaults, default_expense_category: v })}>
                  <SelectTrigger><SelectValue /></SelectTrigger>
                  <SelectContent>
                    {EXPENSE_CATS.map((c) => <SelectItem key={c} value={c}>{EXPENSE_CAT_LABEL[c]}</SelectItem>)}
                  </SelectContent>
                </Select>
              </div>
              <div className="space-y-2 sm:col-span-2">
                <Label>Default Collection Category</Label>
                <Select value={editPartyDefaults.default_collection_category} onValueChange={(v: any) => setEditPartyDefaults({ ...editPartyDefaults, default_collection_category: v })}>
                  <SelectTrigger><SelectValue /></SelectTrigger>
                  <SelectContent>
                    {COLLECTION_CATS.map((c) => <SelectItem key={c} value={c}>{COLLECTION_CAT_LABEL[c]}</SelectItem>)}
                  </SelectContent>
                </Select>
              </div>
            </div>
          </div>
          <DialogFooter>
            <Button variant="outline" onClick={() => setShowEditPartyDialog(false)}>Cancel</Button>
            <Button onClick={() => updatePartyDefaults.mutate()} disabled={updatePartyDefaults.isPending}>
              {updatePartyDefaults.isPending ? "Saving..." : "Save Changes"}
            </Button>
          </DialogFooter>
        </DialogContent>
      </Dialog>

      <div className="space-y-4">
        {!selectedParty ? (
          <Card className="p-12 flex items-center justify-center min-h-96">
            <div className="text-center">
              <Package className="w-12 h-12 text-muted-foreground mx-auto mb-3" />
              <div className="text-lg font-semibold mb-2">No Party Selected</div>
              <div className="text-sm text-muted-foreground">Select a party from the list to view its details and activity</div>
            </div>
          </Card>
        ) : (
          <>
            <Card className="p-6 border-2">
              <div className="flex items-start justify-between mb-4 gap-3">
                <div className="flex-1">
                  <div className="text-2xl font-bold">{selectedParty.name}</div>
                  {/* compact: hide category and default badges to reduce visual noise */}
                </div>
                <div className="flex gap-2">
                  <Button
                    size="sm"
                    variant="outline"
                    onClick={() => {
                      setEditPartyDefaults({
                        party_category: selectedParty.party_category || "customer",
                        default_expense_category: selectedParty.default_expense_category || "labour",
                        default_collection_category: selectedParty.default_collection_category || "rice_sale",
                      });
                      setShowEditPartyDialog(true);
                    }}
                    className="gap-2"
                  >
                    <Edit2 className="w-4 h-4" />
                    Edit
                  </Button>
                  
                  <Button
                    size="sm"
                    variant="outline"
                    onClick={() => setShowAuditTimeline(!showAuditTimeline)}
                    className="gap-2"
                  >
                    <History className="w-4 h-4" />
                    Timeline
                  </Button>
                </div>
              </div>
              <div className="grid grid-cols-2 gap-4 text-sm border-t pt-4">
                <div>
                  <div className="text-xs text-muted-foreground">Created</div>
                  <div className="font-medium">{fmtDate(selectedParty.created_at)}</div>
                </div>
                <div>
                  <div className="text-xs text-muted-foreground">Updated</div>
                  <div className="font-medium">{fmtDate(selectedParty.updated_at)}</div>
                </div>
              </div>

              {showAuditTimeline && (
                <div className="mt-6 pt-6 border-t">
                  <div className="text-sm font-semibold mb-4">Timeline</div>
                  <div className="space-y-2 max-h-80 overflow-y-auto">
                    {timelineEntries.length === 0 ? (
                      <div className="text-xs text-muted-foreground">No timeline events</div>
                    ) : (
                      timelineEntries.map((ev: any) => (
                        <div key={ev.id} className="p-3 bg-muted/50 rounded border text-sm flex items-start justify-between">
                          <div>
                            <div className="font-medium">{ev.summary}</div>
                            <div className="text-xs text-muted-foreground mt-1">{fmtDate(ev.date)}{ev.details?.created_by ? ` · ${getRecordedBy(ev.details.created_by)}` : ""}</div>
                            {ev.type === "audit" && ev.details?.actor_email && (
                              <div className="text-xs text-muted-foreground mt-1">{ev.details.actor_email}</div>
                            )}
                          </div>
                          <div className="flex items-center gap-2">
                            {ev.type === "batch" && (
                              <Link to={`/batches/${ev.details.id}`} className="no-underline">
                                <Button size="sm" variant="ghost">More</Button>
                              </Link>
                            )}
                            <div className="text-xs text-muted-foreground capitalize">{ev.type.replace(/_/g, " ")}</div>
                          </div>
                        </div>
                      ))
                    )}
                  </div>
                </div>
              )}
            </Card>

            <Card className="p-6">
              <div className="mb-4">
                <div className="text-lg font-bold">Activity Overview</div>
                <div className="text-xs text-muted-foreground">All records associated with this party</div>
              </div>
              <div className="grid grid-cols-3 gap-3">
                <StatCard
                  icon={<TrendingUp className="w-5 h-5" />}
                  label="Sales"
                  value={details.sales.length}
                  color="bg-muted/50"
                />
                <StatCard
                  icon={<DollarSign className="w-5 h-5" />}
                  label="Collections"
                  value={details.collections.length}
                  color="bg-muted/50"
                />
                <StatCard
                  icon={<FileText className="w-5 h-5" />}
                  label="Expenses"
                  value={details.expenses.length}
                  color="bg-muted/50"
                />
                <StatCard
                  icon={<Banknote className="w-5 h-5" />}
                  label="Loans"
                  value={details.loans.length}
                  color="bg-muted/50"
                />
                <StatCard
                  icon={<Package2 className="w-5 h-5" />}
                  label="Batches"
                  value={details.batches.length}
                  color="bg-muted/50"
                />
              </div>
            </Card>

            <Card className="p-6 space-y-6">
              <Section title="Sales & Dispatchs" count={details.sales.length}>
                {details.sales.length === 0 ? (
                  <EmptyMessage>No sales recorded for this party.</EmptyMessage>
                ) : (
                  <Table>
                    <TableHeader>
                      <TableRow>
                        <TableHead>Date</TableHead>
                        <TableHead>Dispatch</TableHead>
                        <TableHead className="text-right">Qty</TableHead>
                        <TableHead className="text-right">Amount</TableHead>
                        <TableHead>Batch</TableHead>
                        <TableHead>Recorded By</TableHead>
                        <TableHead className="w-10">Action</TableHead>
                      </TableRow>
                    </TableHeader>
                    <TableBody>
                      {details.sales.map((row: any) => (
                        <TableRow key={row.id}>
                          <TableCell className="text-xs">{fmtDate(row.sale_date)}</TableCell>
                          <TableCell className="text-xs capitalize">{row.dispatch_type} · {String(row.product).replace(/_/g, " ")}</TableCell>
                          <TableCell className="text-right font-mono tabular-nums text-xs">{qtl(row.quantity_qtl)}</TableCell>
                          <TableCell className="text-right font-mono tabular-nums text-xs">{inr(row.total_amount)}</TableCell>
                          <TableCell className="text-xs">{row.paddy_batches?.batch_number || "—"}</TableCell>
                          <TableCell className="text-xs">{getRecordedBy(row.created_by)}</TableCell>
                          <TableCell>
                            <Button
                              size="sm"
                              variant="ghost"
                              onClick={() => {
                                setEditingRecord(row);
                                setEditingRecordType("sale");
                                setShowEditDialog(true);
                              }}
                            >
                              <Edit2 className="w-3.5 h-3.5" />
                            </Button>
                          </TableCell>
                        </TableRow>
                      ))}
                    </TableBody>
                  </Table>
                )}
              </Section>

              <Section title="Loans" count={details.loans.length}>
                {details.loans.length === 0 ? (
                  <EmptyMessage>No loans recorded for this party.</EmptyMessage>
                ) : (
                  <Table>
                    <TableHeader>
                      <TableRow>
                        <TableHead>Date</TableHead>
                        <TableHead>Type</TableHead>
                        <TableHead className="text-right">Amount</TableHead>
                        <TableHead className="text-right">Interest</TableHead>
                        <TableHead>Mode</TableHead>
                        <TableHead>Recorded By</TableHead>
                        <TableHead className="w-10">Action</TableHead>
                      </TableRow>
                    </TableHeader>
                    <TableBody>
                      {details.loans.map((row: any) => (
                        <TableRow key={row.id}>
                          <TableCell className="text-xs">{fmtDate(row.loan_date)}</TableCell>
                          <TableCell className="text-xs capitalize">{row.party_type}</TableCell>
                          <TableCell className="text-right font-mono tabular-nums text-xs">{inr(row.amount)}</TableCell>
                          <TableCell className="text-right font-mono tabular-nums text-xs">{pct(row.interest_rate)}</TableCell>
                          <TableCell className="text-xs uppercase">{row.payment_mode}</TableCell>
                          <TableCell className="text-xs">{getRecordedBy(row.created_by)}</TableCell>
                          <TableCell>
                            <Button
                              size="sm"
                              variant="ghost"
                              onClick={() => {
                                setEditingRecord(row);
                                setEditingRecordType("loan");
                                setShowEditDialog(true);
                              }}
                            >
                              <Edit2 className="w-3.5 h-3.5" />
                            </Button>
                          </TableCell>
                        </TableRow>
                      ))}
                    </TableBody>
                  </Table>
                )}
              </Section>

              <Section title="Expenses" count={details.expenses.length}>
                {details.expenses.length === 0 ? (
                  <EmptyMessage>No expenses recorded for this party.</EmptyMessage>
                ) : (
                  <Table>
                    <TableHeader>
                      <TableRow>
                        <TableHead>Date</TableHead>
                        <TableHead>Category</TableHead>
                        <TableHead className="text-right">Amount</TableHead>
                        <TableHead>Mode</TableHead>
                        <TableHead>Recorded By</TableHead>
                        <TableHead className="w-10">Action</TableHead>
                      </TableRow>
                    </TableHeader>
                    <TableBody>
                      {details.expenses.map((row: any) => (
                        <TableRow key={row.id}>
                          <TableCell className="text-xs">{fmtDate(row.expense_date)}</TableCell>
                          <TableCell className="text-xs">{row.category}</TableCell>
                          <TableCell className="text-right font-mono tabular-nums text-xs">{inr(row.amount)}</TableCell>
                          <TableCell className="text-xs uppercase">{row.payment_mode}</TableCell>
                          <TableCell className="text-xs">{getRecordedBy(row.created_by)}</TableCell>
                          <TableCell>
                            <Button
                              size="sm"
                              variant="ghost"
                              onClick={() => {
                                setEditingRecord(row);
                                setEditingRecordType("expense");
                                setShowEditDialog(true);
                              }}
                            >
                              <Edit2 className="w-3.5 h-3.5" />
                            </Button>
                          </TableCell>
                        </TableRow>
                      ))}
                    </TableBody>
                  </Table>
                )}
              </Section>

              <Section title="Collections" count={details.collections.length}>
                {details.collections.length === 0 ? (
                  <EmptyMessage>No collections recorded for this party.</EmptyMessage>
                ) : (
                  <Table>
                    <TableHeader>
                      <TableRow>
                        <TableHead>Date</TableHead>
                        <TableHead className="text-right">Amount</TableHead>
                        <TableHead>Mode</TableHead>
                        <TableHead>Reference</TableHead>
                        <TableHead>Recorded By</TableHead>
                        <TableHead className="w-10">Action</TableHead>
                      </TableRow>
                    </TableHeader>
                    <TableBody>
                      {details.collections.map((row: any) => (
                        <TableRow key={row.id}>
                          <TableCell className="text-xs">{fmtDate(row.receipt_date)}</TableCell>
                          <TableCell className="text-right font-mono tabular-nums text-xs">{inr(row.amount)}</TableCell>
                          <TableCell className="text-xs uppercase">{row.payment_mode}</TableCell>
                          <TableCell className="text-xs">{row.reference || row.notes || "—"}</TableCell>
                          <TableCell className="text-xs">{getRecordedBy(row.created_by)}</TableCell>
                          <TableCell>
                            <Button
                              size="sm"
                              variant="ghost"
                              onClick={() => {
                                setEditingRecord(row);
                                setEditingRecordType("collection");
                                setShowEditDialog(true);
                              }}
                            >
                              <Edit2 className="w-3.5 h-3.5" />
                            </Button>
                          </TableCell>
                        </TableRow>
                      ))}
                    </TableBody>
                  </Table>
                )}
              </Section>

              <Section title="Owned Batches" count={details.batches.length}>
                {details.batches.length === 0 ? (
                  <EmptyMessage>No batches linked to this party.</EmptyMessage>
                ) : (
                  <Table>
                    <TableHeader>
                      <TableRow>
                        <TableHead>Batch</TableHead>
                        <TableHead>Type</TableHead>
                        <TableHead className="text-right">Net Qty</TableHead>
                        <TableHead>Variety</TableHead>
                        <TableHead className="w-10">Action</TableHead>
                      </TableRow>
                    </TableHeader>
                    <TableBody>
                      {details.batches.map((row: any) => (
                        <TableRow key={row.id}>
                          <TableCell className="text-xs">{row.batch_number}</TableCell>
                          <TableCell className="text-xs capitalize">{row.owner_type}</TableCell>
                          <TableCell className="text-right font-mono tabular-nums text-xs">{qtl(row.net_quantity_qtl)}</TableCell>
                          <TableCell className="text-xs">{row.variety || "—"}</TableCell>
                          <TableCell>
                            <Button
                              size="sm"
                              variant="ghost"
                              onClick={() => {
                                setEditingRecord(row);
                                setEditingRecordType("batch");
                                setShowEditDialog(true);
                              }}
                            >
                              <Edit2 className="w-3.5 h-3.5" />
                            </Button>
                          </TableCell>
                        </TableRow>
                      ))}
                    </TableBody>
                  </Table>
                )}
              </Section>
            </Card>
          </>
        )}
      </div>

      <Dialog open={showBatchDialog} onOpenChange={setShowBatchDialog}>
        <DialogContent className="max-w-2xl max-h-96 overflow-y-auto">
          <DialogHeader>
            <DialogTitle>Batch Details</DialogTitle>
          </DialogHeader>
          {!selectedBatch ? (
            <div className="text-sm text-muted-foreground py-6">No batch selected</div>
          ) : (
            <div className="space-y-4 py-2">
              <div>
                <div className="text-sm text-muted-foreground">Batch</div>
                <div className="font-medium">{selectedBatch.batch_number}</div>
              </div>
              <div className="grid grid-cols-2 gap-4">
                <div>
                  <div className="text-sm text-muted-foreground">Owner Type</div>
                  <div className="font-medium capitalize">{selectedBatch.owner_type}</div>
                </div>
                <div>
                  <div className="text-sm text-muted-foreground">Owner Name</div>
                  <div className="font-medium">{selectedBatch.owner_name || "—"}</div>
                </div>
                <div>
                  <div className="text-sm text-muted-foreground">Net Qty</div>
                  <div className="font-medium">{qtl(selectedBatch.net_quantity_qtl)}</div>
                </div>
                <div>
                  <div className="text-sm text-muted-foreground">Variety</div>
                  <div className="font-medium">{selectedBatch.variety || "—"}</div>
                </div>
              </div>

              <div>
                <div className="text-sm font-semibold">Sales for this batch</div>
                {batchDetails.sales.length === 0 ? (
                  <div className="text-xs text-muted-foreground py-4">No sales linked to this batch.</div>
                ) : (
                  <div className="space-y-2 py-2">
                    {batchDetails.sales.map((s: any) => (
                      <div key={s.id} className="p-2 border rounded text-sm flex items-center justify-between">
                        <div>
                          <div className="font-medium">{s.product} · {qtl(s.quantity_qtl)} Qtl</div>
                          <div className="text-xs text-muted-foreground">{fmtDate(s.sale_date)} · {inr(s.total_amount)}</div>
                        </div>
                        <div className="text-xs text-muted-foreground">{getRecordedBy(s.created_by)}</div>
                      </div>
                    ))}
                  </div>
                )}
              </div>
            </div>
          )}
          <DialogFooter>
            <Button variant="outline" onClick={() => setShowBatchDialog(false)}>Close</Button>
          </DialogFooter>
        </DialogContent>
      </Dialog>

      {/* Generic Edit Dialog */}
      <Dialog open={showEditDialog} onOpenChange={setShowEditDialog}>
        <DialogContent className="max-w-2xl max-h-96 overflow-y-auto">
          <DialogHeader>
            <DialogTitle>Edit {editingRecordType && editingRecordType.charAt(0).toUpperCase() + editingRecordType.slice(1)}</DialogTitle>
          </DialogHeader>

          {editingRecord && editingRecordType === "expense" && (
            <div className="space-y-4 py-2">
              <div className="grid grid-cols-2 gap-4">
                <div className="space-y-2">
                  <Label>Date</Label>
                  <Input
                    type="date"
                    value={editingRecord.expense_date || ""}
                    onChange={(e) => setEditingRecord({ ...editingRecord, expense_date: e.target.value })}
                  />
                </div>
                <div className="space-y-2">
                  <Label>Category</Label>
                  <Select
                    value={editingRecord.category || ""}
                    onValueChange={(v) => setEditingRecord({ ...editingRecord, category: v })}
                  >
                    <SelectTrigger><SelectValue /></SelectTrigger>
                    <SelectContent>
                      {EXPENSE_CATS.map((c) => <SelectItem key={c} value={c}>{EXPENSE_CAT_LABEL[c]}</SelectItem>)}
                    </SelectContent>
                  </Select>
                </div>
              </div>
              <div className="grid grid-cols-2 gap-4">
                <div className="space-y-2">
                  <Label>Amount (₹)</Label>
                  <Input
                    type="number"
                    step="0.01"
                    value={editingRecord.amount || ""}
                    onChange={(e) => setEditingRecord({ ...editingRecord, amount: parseFloat(e.target.value) })}
                  />
                </div>
                <div className="space-y-2">
                  <Label>Payment Mode</Label>
                  <Select
                    value={editingRecord.payment_mode || ""}
                    onValueChange={(v) => setEditingRecord({ ...editingRecord, payment_mode: v })}
                  >
                    <SelectTrigger><SelectValue /></SelectTrigger>
                    <SelectContent>
                      <SelectItem value="cash">Cash</SelectItem>
                      <SelectItem value="bank">Bank</SelectItem>
                      <SelectItem value="credit">Credit</SelectItem>
                    </SelectContent>
                  </Select>
                </div>
              </div>
              <div className="space-y-2">
                <Label>Notes</Label>
                <Input
                  value={editingRecord.notes || ""}
                  onChange={(e) => setEditingRecord({ ...editingRecord, notes: e.target.value })}
                  placeholder="Notes"
                />
              </div>
            </div>
          )}

          {editingRecord && editingRecordType === "collection" && (
            <div className="space-y-4 py-2">
              <div className="grid grid-cols-2 gap-4">
                <div className="space-y-2">
                  <Label>Date</Label>
                  <Input
                    type="date"
                    value={editingRecord.receipt_date || ""}
                    onChange={(e) => setEditingRecord({ ...editingRecord, receipt_date: e.target.value })}
                  />
                </div>
                <div className="space-y-2">
                  <Label>Amount (₹)</Label>
                  <Input
                    type="number"
                    step="0.01"
                    value={editingRecord.amount || ""}
                    onChange={(e) => setEditingRecord({ ...editingRecord, amount: parseFloat(e.target.value) })}
                  />
                </div>
              </div>
              <div className="grid grid-cols-2 gap-4">
                <div className="space-y-2">
                  <Label>Payment Mode</Label>
                  <Select
                    value={editingRecord.payment_mode || ""}
                    onValueChange={(v) => setEditingRecord({ ...editingRecord, payment_mode: v })}
                  >
                    <SelectTrigger><SelectValue /></SelectTrigger>
                    <SelectContent>
                      <SelectItem value="cash">Cash</SelectItem>
                      <SelectItem value="bank">Bank</SelectItem>
                    </SelectContent>
                  </Select>
                </div>
                <div className="space-y-2">
                  <Label>Reference</Label>
                  <Input
                    value={editingRecord.reference || ""}
                    onChange={(e) => setEditingRecord({ ...editingRecord, reference: e.target.value })}
                    placeholder="Cheque, UTR, etc."
                  />
                </div>
              </div>
              <div className="space-y-2">
                <Label>Notes</Label>
                <Input
                  value={editingRecord.notes || ""}
                  onChange={(e) => setEditingRecord({ ...editingRecord, notes: e.target.value })}
                  placeholder="Notes"
                />
              </div>
            </div>
          )}

          {editingRecord && editingRecordType === "sale" && (
            <div className="space-y-4 py-2">
              <div className="grid grid-cols-2 gap-4">
                <div className="space-y-2">
                  <Label>Date</Label>
                  <Input
                    type="date"
                    value={editingRecord.sale_date || ""}
                    onChange={(e) => setEditingRecord({ ...editingRecord, sale_date: e.target.value })}
                  />
                </div>
                <div className="space-y-2">
                  <Label>Quantity (Qtl)</Label>
                  <Input
                    type="number"
                    step="0.001"
                    value={editingRecord.quantity_qtl || ""}
                    onChange={(e) => setEditingRecord({ ...editingRecord, quantity_qtl: parseFloat(e.target.value) })}
                  />
                </div>
              </div>
              <div className="grid grid-cols-2 gap-4">
                <div className="space-y-2">
                  <Label>Amount (₹)</Label>
                  <Input
                    type="number"
                    step="0.01"
                    value={editingRecord.total_amount || ""}
                    onChange={(e) => setEditingRecord({ ...editingRecord, total_amount: parseFloat(e.target.value) })}
                  />
                </div>
                <div className="space-y-2">
                  <Label>Truck Number</Label>
                  <Input
                    value={editingRecord.truck_number || ""}
                    onChange={(e) => setEditingRecord({ ...editingRecord, truck_number: e.target.value })}
                    placeholder="Truck number"
                  />
                </div>
              </div>
              <div className="space-y-2">
                <Label>Notes</Label>
                <Input
                  value={editingRecord.notes || ""}
                  onChange={(e) => setEditingRecord({ ...editingRecord, notes: e.target.value })}
                  placeholder="Notes"
                />
              </div>
            </div>
          )}

          {editingRecord && editingRecordType === "loan" && (
            <div className="space-y-4 py-2">
              <div className="grid grid-cols-2 gap-4">
                <div className="space-y-2">
                  <Label>Date</Label>
                  <Input
                    type="date"
                    value={editingRecord.loan_date || ""}
                    onChange={(e) => setEditingRecord({ ...editingRecord, loan_date: e.target.value })}
                  />
                </div>
                <div className="space-y-2">
                  <Label>Amount (₹)</Label>
                  <Input
                    type="number"
                    step="0.01"
                    value={editingRecord.amount || ""}
                    onChange={(e) => setEditingRecord({ ...editingRecord, amount: parseFloat(e.target.value) })}
                  />
                </div>
              </div>
              <div className="grid grid-cols-2 gap-4">
                <div className="space-y-2">
                  <Label>Interest Rate (%)</Label>
                  <Input
                    type="number"
                    step="0.01"
                    value={editingRecord.interest_rate || ""}
                    onChange={(e) => setEditingRecord({ ...editingRecord, interest_rate: parseFloat(e.target.value) })}
                  />
                </div>
                <div className="space-y-2">
                  <Label>Payment Mode</Label>
                  <Select
                    value={editingRecord.payment_mode || ""}
                    onValueChange={(v) => setEditingRecord({ ...editingRecord, payment_mode: v })}
                  >
                    <SelectTrigger><SelectValue /></SelectTrigger>
                    <SelectContent>
                      <SelectItem value="cash">Cash</SelectItem>
                      <SelectItem value="bank">Bank</SelectItem>
                    </SelectContent>
                  </Select>
                </div>
              </div>
              <div className="space-y-2">
                <Label>Notes</Label>
                <Input
                  value={editingRecord.notes || ""}
                  onChange={(e) => setEditingRecord({ ...editingRecord, notes: e.target.value })}
                  placeholder="Notes"
                />
              </div>
            </div>
          )}

          {editingRecord && editingRecordType === "batch" && (
            <div className="space-y-4 py-2">
              <div className="grid grid-cols-2 gap-4">
                <div className="space-y-2">
                  <Label>Batch Number</Label>
                  <Input
                    value={editingRecord.batch_number || ""}
                    onChange={(e) => setEditingRecord({ ...editingRecord, batch_number: e.target.value })}
                    placeholder="Batch number"
                  />
                </div>
                <div className="space-y-2">
                  <Label>Owner Type</Label>
                  <Select
                    value={editingRecord.owner_type || ""}
                    onValueChange={(v) => setEditingRecord({ ...editingRecord, owner_type: v })}
                  >
                    <SelectTrigger><SelectValue /></SelectTrigger>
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
              <div className="grid grid-cols-2 gap-4">
                <div className="space-y-2">
                  <Label>Net Quantity (Qtl)</Label>
                  <Input
                    type="number"
                    step="0.001"
                    value={editingRecord.net_quantity_qtl || ""}
                    onChange={(e) => setEditingRecord({ ...editingRecord, net_quantity_qtl: parseFloat(e.target.value) })}
                  />
                </div>
                <div className="space-y-2">
                  <Label>Variety</Label>
                  <Input
                    value={editingRecord.variety || ""}
                    onChange={(e) => setEditingRecord({ ...editingRecord, variety: e.target.value })}
                    placeholder="Variety"
                  />
                </div>
              </div>
              <div className="space-y-2">
                <Label>Owner Name</Label>
                <Input
                  value={editingRecord.owner_name || ""}
                  onChange={(e) => setEditingRecord({ ...editingRecord, owner_name: e.target.value })}
                  placeholder="Owner name"
                />
              </div>
            </div>
          )}

          <DialogFooter>
            <Button variant="outline" onClick={() => setShowEditDialog(false)}>Cancel</Button>
            <Button onClick={() => updateRecord.mutate()} disabled={updateRecord.isPending}>
              {updateRecord.isPending ? "Saving..." : "Save Changes"}
            </Button>
          </DialogFooter>
        </DialogContent>
      </Dialog>
    </div>
  );
}

function StatCard({ icon, label, value, color }: { icon: React.ReactNode; label: string; value: number; color: string }) {
  return (
    <div className={`${color} p-3 rounded-lg border`}>
      <div className="flex items-center gap-2">
        <div className="text-muted-foreground">{icon}</div>
        <div>
          <div className="text-xs text-muted-foreground font-medium">{label}</div>
          <div className="text-lg font-bold">{value}</div>
        </div>
      </div>
    </div>
  );
}

function Section({ title, count, children }: { title: string; count: number; children: React.ReactNode }) {
  return (
    <div>
      <div className="flex items-center justify-between mb-3">
        <div className="text-sm font-semibold">{title}</div>
        <Badge variant="secondary">{count}</Badge>
      </div>
      {children}
    </div>
  );
}

function EmptyMessage({ children }: { children: React.ReactNode }) {
  return <div className="text-sm text-muted-foreground py-6">{children}</div>;
}
