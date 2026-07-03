import { createFileRoute, Link } from "@tanstack/react-router";
import { useQuery, useMutation, useQueryClient } from "@tanstack/react-query";
import { useState } from "react";
import { supabase } from "@/integrations/supabase/client";
import { PageHeader } from "@/components/page-header";
import { Card } from "@/components/ui/card";
import { Input } from "@/components/ui/input";
import { Label } from "@/components/ui/label";
import { Badge } from "@/components/ui/badge";
import { Button } from "@/components/ui/button";
import { Dialog, DialogContent, DialogHeader, DialogTitle, DialogTrigger, DialogFooter } from "@/components/ui/dialog";
import { Table, TableBody, TableCell, TableHead, TableHeader, TableRow } from "@/components/ui/table";
import { Select, SelectContent, SelectItem, SelectTrigger, SelectValue } from "@/components/ui/select";
import { qtl, fmtDate } from "@/lib/format";
import { ChevronRight, Zap, Plus, Trash2, Search } from "lucide-react";
import { toast } from "sonner";
import { filterBySearch, sortByKey, SortDirection, paginate } from "@/lib/table-utils";
import { TableSortHeader } from "@/components/table-sort-header";
import { PaginationControls } from "@/components/pagination-controls";

export const Route = createFileRoute("/_authenticated/batches/")({ component: Page });

type IssueRow = { batchId: string; qty: string };

function Page() {
  const qc = useQueryClient();
  const activeRole = typeof window !== "undefined" ? localStorage.getItem("mill.activeRole") : null;
  const isOwner = activeRole === "owner";
  
  const [q, setQ] = useState("");
  const [sortKey, setSortKey] = useState<string | null>(null);
  const [sortDirection, setSortDirection] = useState<SortDirection>(null);
  const [currentPage, setCurrentPage] = useState(1);
  const [dialogOpen, setDialogOpen] = useState(false);
  const [issueRows, setIssueRows] = useState<IssueRow[]>([{ batchId: "", qty: "" }]);
  const [issueSearch, setIssueSearch] = useState("");
  const [issueFilter, setIssueFilter] = useState("");
  
  const { data } = useQuery({
    queryKey: ["batches"],
    queryFn: async () => (await supabase.from("paddy_batches").select("*").order("created_at",{ascending:false})).data ?? [],
  });
  
  const availableBatches = (data ?? []).filter((b: any) => Number(b.remaining_qtl) > 0).sort((a: any, b: any) => Number(b.remaining_qtl) - Number(a.remaining_qtl));
  
  const issueToProd = useMutation({
    mutationFn: async () => {
      const validRows = issueRows.filter(r => r.batchId && r.qty);
      if (validRows.length === 0) throw new Error("Select at least one batch with quantity");
      
      for (const row of validRows) {
        const qty = +row.qty;
        if (!qty || qty <= 0) throw new Error("All quantities must be positive");
        const batchResult = await supabase.from("paddy_batches").select("id, batch_number, remaining_qtl").eq("id", row.batchId).maybeSingle();
        if (batchResult.error) throw batchResult.error;
        const batch = batchResult.data;
        if (!batch) throw new Error("Batch not found");
        if (qty > Number(batch.remaining_qtl)) throw new Error(`Batch ${batch.batch_number}: Cannot issue more than ${qtl(Number(batch.remaining_qtl))} qtl`);
      }
      
      for (const row of validRows) {
        const qty = +row.qty;
        const batchResult = await supabase.from("paddy_batches").select("id, batch_number, remaining_qtl, net_quantity_qtl").eq("id", row.batchId).maybeSingle();
        if (batchResult.error) throw batchResult.error;
        const batch = batchResult.data;
        if (!batch) throw new Error("Batch not found");

        const remaining_before = Number(batch.remaining_qtl || 0);
        const net = Number(batch.net_quantity_qtl || 0);
        const existingRequested = 0; // don't rely on production_request_quantity existing in DB; derive from net - remaining instead
        const addToRequested = qty;
        const baseRequested = (!isNaN(existingRequested) && existingRequested > 0) ? existingRequested : (isNaN(net - remaining_before) ? 0 : Math.max(0, net - remaining_before));
        const newRequested = baseRequested + addToRequested;

        // Try to update request qty + date as well; if DB doesn't have those columns, fallback to updating only remaining_qtl
        const updateWithRequest: any = {
          remaining_qtl: remaining_before - qty,
          production_request_quantity: newRequested,
        };
        if (!batch.production_request_date) updateWithRequest.production_request_date = new Date().toISOString();

        let res = await supabase.from("paddy_batches").update(updateWithRequest).eq("id", row.batchId);
        if (res.error) {
          const msg = String(res.error.message || res.error.details || "");
          if (msg.toLowerCase().includes("column") && msg.toLowerCase().includes("does not exist")) {
            // fallback
            const { error } = await supabase.from("paddy_batches").update({ remaining_qtl: remaining_before - qty }).eq("id", row.batchId);
            if (error) throw error;
          } else {
            throw res.error;
          }
        }
      }
    },
    onSuccess: () => {
      toast.success("All batches issued to production");
      qc.invalidateQueries({ queryKey: ["batches"] });
      qc.invalidateQueries({ queryKey: ["batches-for-production"] });
      setDialogOpen(false);
      setIssueRows([{ batchId: "", qty: "" }]);
    },
    onError: (e: any) => toast.error(e.message),
  });
  
  const rows = (data ?? []).filter((b: any) =>
    !q || b.batch_number.toLowerCase().includes(q.toLowerCase()) || b.owner_name.toLowerCase().includes(q.toLowerCase()) || (b.variety || "").toLowerCase().includes(q.toLowerCase())
  );
  
  // Sort the rows
  const sortedRows = sortByKey(rows, { key: sortKey, direction: sortDirection });
  
  // Paginate the results
  const pageSize = 15;
  const { items: pageItems, total, totalPages } = paginate(sortedRows, currentPage, pageSize);
  
  const handleSort = (newKey: string) => {
    if (sortKey === newKey) {
      // Cycle through: asc -> desc -> none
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
    setCurrentPage(1); // Reset to first page on sort
  };
  
  const statusTone: Record<string, string> = { available: "bg-success/15 text-success", drying: "bg-warning/20 text-warning-foreground", in_production: "bg-accent/20 text-accent-foreground", consumed: "bg-muted text-muted-foreground" };

  return (
    <div className="max-w-7xl mx-auto">
      <PageHeader 
        title="Paddy Batches" 
        description={isOwner ? "All paddy batches. Click 'Issue to Production' to send to production operators." : "All paddy batches with current stock and status."} 
        actions={
          <div className="flex gap-2 items-center">
            <Input placeholder="Search batch / owner / variety" value={q} onChange={(e)=>setQ(e.target.value)} className="w-64"/>
            {isOwner && (
              <Dialog open={dialogOpen} onOpenChange={setDialogOpen}>
                <DialogTrigger asChild>
                  <Button className="gap-2">
                    <Zap className="h-4 w-4" />
                    Issue to Production Manager
                  </Button>
                </DialogTrigger>
                <DialogContent className="max-w-2xl">
                  <DialogHeader>
                    <DialogTitle>Issue Batches to Production Manager</DialogTitle>
                  </DialogHeader>
                  <div className="space-y-4">
                    {issueRows.map((row, idx) => {
                      const selectedBatch = data?.find((b: any) => b.id === row.batchId);
                      return (
                        <div key={idx} className="space-y-2 p-3 border rounded-lg">
                          <div className="grid grid-cols-1 md:grid-cols-2 gap-3">
                            <div className="space-y-2">
                              <Label>Select Batch</Label>
                              <Select value={row.batchId} onValueChange={(val) => {
                                const newRows = [...issueRows];
                                newRows[idx].batchId = val;
                                setIssueRows(newRows);
                              }}>
                                <SelectTrigger>
                                  <SelectValue placeholder="Choose a batch..." />
                                </SelectTrigger>
                                <SelectContent>
                                  <div className="p-2">
                                    <div className="flex gap-2">
                                      <Input placeholder="Search batches (number / owner / variety)" value={issueSearch} onChange={(e) => setIssueSearch(e.target.value)} />
                                      <Button variant="outline" onClick={() => setIssueFilter(issueSearch)}>
                                        <Search className="h-4 w-4 mr-1" />
                                      </Button>
                                      <Button variant="ghost" onClick={() => { setIssueSearch(""); setIssueFilter(""); }}>Clear</Button>
                                    </div>
                                  </div>
                                  {availableBatches
                                    .filter((b: any) => !issueFilter || (`${b.batch_number} ${b.owner_name} ${b.variety || ""}`).toLowerCase().includes(issueFilter.toLowerCase()))
                                    .map((b: any) => {
                                      return (
                                        <SelectItem key={b.id} value={b.id}>
                                          {b.batch_number} · {b.owner_name} · {qtl(b.remaining_qtl)} available
                                        </SelectItem>
                                      );
                                    })}
                                </SelectContent>
                              </Select>
                            </div>
                            <div className="space-y-2">
                              <Label>Quantity (qtl) {selectedBatch && `- Max: ${qtl(selectedBatch.remaining_qtl)}`}</Label>
                              <div className="flex gap-2">
                                <Input 
                                  type="number" 
                                  step="0.001" 
                                  value={row.qty} 
                                  onChange={(e) => {
                                    const newRows = [...issueRows];
                                    newRows[idx].qty = e.target.value;
                                    setIssueRows(newRows);
                                  }}
                                  placeholder="Enter quantity"
                                  max={selectedBatch?.remaining_qtl}
                                />
                                {issueRows.length > 1 && (
                                  <Button 
                                    variant="ghost" 
                                    size="icon"
                                    onClick={() => setIssueRows(issueRows.filter((_, i) => i !== idx))}
                                  >
                                    <Trash2 className="h-4 w-4" />
                                  </Button>
                                )}
                              </div>
                            </div>
                          </div>
                        </div>
                      );
                    })}
                  </div>
                  <Button 
                    variant="outline" 
                    onClick={() => setIssueRows([...issueRows, { batchId: "", qty: "" }])}
                    className="w-full gap-2"
                  >
                    <Plus className="h-4 w-4" />
                    Add Another Batch
                  </Button>
                  <DialogFooter>
                    <Button variant="outline" onClick={() => setDialogOpen(false)}>Cancel</Button>
                    <Button 
                      onClick={() => issueToProd.mutate()}
                      disabled={issueToProd.isPending}
                    >
                      {issueToProd.isPending ? "Issuing..." : "Issue to Production Manager"}
                    </Button>
                  </DialogFooter>
                </DialogContent>
              </Dialog>
            )}
          </div>
        } 
      />
      <Card>
        <Table>
          <TableHeader><TableRow>
            <TableHead>
              <TableSortHeader 
                label="Batch" 
                sortKey="batch_number"
                currentSort={{ key: sortKey, direction: sortDirection }}
                onSort={handleSort}
              />
            </TableHead>
            <TableHead>
              <TableSortHeader 
                label="Owner" 
                sortKey="owner_name"
                currentSort={{ key: sortKey, direction: sortDirection }}
                onSort={handleSort}
              />
            </TableHead>
            <TableHead>
              <TableSortHeader 
                label="Variety" 
                sortKey="variety"
                currentSort={{ key: sortKey, direction: sortDirection }}
                onSort={handleSort}
              />
            </TableHead>
            <TableHead className="text-right">
              <TableSortHeader 
                label="Total" 
                sortKey="net_quantity_qtl"
                currentSort={{ key: sortKey, direction: sortDirection }}
                onSort={handleSort}
              />
            </TableHead>
            <TableHead className="text-right">
              <TableSortHeader 
                label="Remaining" 
                sortKey="remaining_qtl"
                currentSort={{ key: sortKey, direction: sortDirection }}
                onSort={handleSort}
              />
            </TableHead>
            <TableHead>
              <TableSortHeader 
                label="Moisture" 
                sortKey="moisture_pct"
                currentSort={{ key: sortKey, direction: sortDirection }}
                onSort={handleSort}
              />
            </TableHead>
            <TableHead>
              <TableSortHeader 
                label="Location" 
                sortKey="location"
                currentSort={{ key: sortKey, direction: sortDirection }}
                onSort={handleSort}
              />
            </TableHead>
            <TableHead>
              <TableSortHeader 
                label="Status" 
                sortKey="status"
                currentSort={{ key: sortKey, direction: sortDirection }}
                onSort={handleSort}
              />
            </TableHead>
            <TableHead>
              <TableSortHeader 
                label="Issued" 
                sortKey="production_request_quantity"
                currentSort={{ key: sortKey, direction: sortDirection }}
                onSort={handleSort}
              />
            </TableHead>
          </TableRow></TableHeader>
          <TableBody>
            {pageItems.map((b: any) => (
              <TableRow key={b.id} className="cursor-pointer hover:bg-muted/40" onClick={() => window.location.assign(`/batches/${b.id}`)}>
                <TableCell className="font-mono text-primary">{b.batch_number}</TableCell>
                <TableCell>{b.owner_name}<div className="text-xs text-muted-foreground capitalize">{b.owner_type}</div></TableCell>
                <TableCell>{b.variety || "—"}</TableCell>
                <TableCell className="text-right font-mono tabular-nums">{qtl(b.net_quantity_qtl)}</TableCell>
                <TableCell className="text-right font-mono tabular-nums font-semibold">{qtl(b.remaining_qtl)}</TableCell>
                <TableCell>{b.moisture_pct ? `${b.moisture_pct}%` : "—"}</TableCell>
                <TableCell className="text-sm">{b.location || "—"}</TableCell>
                <TableCell><Badge variant="secondary" className={statusTone[b.status]}>{b.status.replace("_"," ")}</Badge></TableCell>
                <TableCell className="text-sm font-mono">
                  {(() => {
                    const net = Number(b.net_quantity_qtl);
                    const remaining = Number(b.remaining_qtl);
                    let issued = 0;
                    if (!isNaN(net) && !isNaN(remaining)) {
                      issued = net - remaining;
                    } else {
                      issued = Number(b.production_request_quantity ?? 0);
                    }
                    return issued > 0 ? qtl(issued) : "—";
                  })()}
                </TableCell>
              </TableRow>
            ))}
            {pageItems.length === 0 && <TableRow><TableCell colSpan={10} className="text-center text-muted-foreground py-8">No batches found.</TableCell></TableRow>}
          </TableBody>
        </Table>
        {totalPages > 1 && (
          <PaginationControls
            currentPage={currentPage}
            totalPages={totalPages}
            total={total}
            itemsPerPage={pageSize}
            onPageChange={setCurrentPage}
          />
        )}
      </Card>
    </div>
  );
}
