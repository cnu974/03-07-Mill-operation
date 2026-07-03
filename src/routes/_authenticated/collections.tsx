import { createFileRoute } from "@tanstack/react-router";
import { useState } from "react";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { supabase } from "@/integrations/supabase/client";
import { PageHeader } from "@/components/page-header";
import { Card } from "@/components/ui/card";
import { Input } from "@/components/ui/input";
import { Label } from "@/components/ui/label";
import { Button } from "@/components/ui/button";
import { Select, SelectContent, SelectItem, SelectTrigger, SelectValue } from "@/components/ui/select";
import { Table, TableBody, TableCell, TableHead, TableHeader, TableRow } from "@/components/ui/table";
import { toast } from "sonner";
import { inr, fmtDate } from "@/lib/format";

export const Route = createFileRoute("/_authenticated/collections")({
  head: () => ({ meta: [{ title: "Collections — Rice Mill Ops" }] }),
  component: Collections,
});

const PARTY_CATS = ["supplier","customer","service_provider","government","own"] as const;
const PARTY_CAT_LABEL: Record<string,string> = {
  supplier:"Supplier",
  customer:"Customer",
  service_provider:"Service Provider",
  government:"Government",
  own:"Own"
};

const COLLECTION_CATS = ["rice_sale","byproduct_sale","advance_received","refund_settlement","loan_repayment","other"] as const;
const COLLECTION_CAT_LABEL: Record<string,string> = {
  rice_sale:"Rice Sale",
  byproduct_sale:"By-product Sale",
  advance_received:"Advance Received",
  refund_settlement:"Refund Settlement",
  loan_repayment:"Loan Repayment",
  other:"Other"
};

function Collections() {
  const qc = useQueryClient();
  const [form, setForm] = useState({
    receipt_date: new Date().toISOString().slice(0,10),
    party_id: "",
    collection_category: "rice_sale" as typeof COLLECTION_CATS[number],
    amount: "",
    payment_mode: "cash" as "cash"|"bank"|"upi"|"cheque"|"credit",
    reference: "",
  });
  const [partySearch, setPartySearch] = useState("");

  const { data: parties } = useQuery({ queryKey: ["parties"], queryFn: async () => (await supabase.from("parties").select("*").order("name")).data ?? [] });
  const { data: recent } = useQuery({ queryKey: ["recent-collections"], queryFn: async () => (await supabase.from("collections").select("*, parties(name)").order("created_at",{ascending:false}).limit(10)).data ?? [] });

  const selected = parties?.find((p: any) => p.id === form.party_id);

  const handlePartySelect = (partyId: string) => {
    const party = parties?.find((p: any) => p.id === partyId);
    setForm({
      ...form,
      party_id: partyId,
      collection_category: party?.default_collection_category || "rice_sale",
    });
  };

  const create = useMutation({
    mutationFn: async () => {
      if (!form.party_id) throw new Error("Select party");
      const amt = +form.amount;
      if (!amt || amt <= 0) throw new Error("Amount must be positive");
      const { error } = await supabase.from("collections").insert({
        receipt_date: form.receipt_date,
        party_id: form.party_id,
        collection_category: form.collection_category,
        amount: amt,
        payment_mode: form.payment_mode,
        reference: form.reference || null,
      });
      if (error) throw error;
    },
    onSuccess: () => { toast.success("Collection recorded"); qc.invalidateQueries(); setForm({ ...form, amount: "", reference: "", collection_category: "rice_sale" }); },
    onError: (e: any) => toast.error(e.message),
  });

  return (
    <div className="max-w-6xl mx-auto">
      <PageHeader title="Collections" description="Receive payments from customers and manage party records." />
      <div className="grid lg:grid-cols-3 gap-6">
        <Card className="lg:col-span-2 p-6">
          <form onSubmit={(e)=>{e.preventDefault(); create.mutate();}} className="grid sm:grid-cols-2 gap-4">
            <div className="space-y-2"><Label>Date</Label><Input type="date" value={form.receipt_date} onChange={(e)=>setForm({...form, receipt_date: e.target.value})}/></div>
            <div className="space-y-2">
              <Label>Party Name</Label>
              <Select value={form.party_id} onValueChange={handlePartySelect}>
                <SelectTrigger><SelectValue placeholder="Select party"/></SelectTrigger>
                <SelectContent>
                  <div className="px-2 pb-2">
                    <Input
                      autoFocus
                      placeholder="Search parties..."
                      value={partySearch}
                      onChange={(e) => setPartySearch(e.target.value)}
                      className="w-full"
                    />
                  </div>
                  {(parties ?? []).filter((p: any) =>
                    p.name.toLowerCase().includes(partySearch.toLowerCase()) ||
                    p.party_category.toLowerCase().includes(partySearch.toLowerCase())
                  ).map((p: any) => <SelectItem key={p.id} value={p.id}>{p.name}</SelectItem>)}
                </SelectContent>
              </Select>
            </div>
            <div className="space-y-2">
              <Label>Party Category</Label>
              <div className={`rounded-md border border-input bg-muted/50 px-3 py-2 text-sm ${selected ? "" : "text-muted-foreground"}`}>
                {selected ? PARTY_CAT_LABEL[selected.party_category] : "Select a party to view category"}
              </div>
            </div>
            <div className="space-y-2">
              <Label>Collection Category</Label>
              <Select value={form.collection_category} onValueChange={(v: any)=>setForm({...form, collection_category: v})}>
                <SelectTrigger><SelectValue/></SelectTrigger>
                <SelectContent>
                  {COLLECTION_CATS.map(c => <SelectItem key={c} value={c}>{COLLECTION_CAT_LABEL[c]}</SelectItem>)}
                </SelectContent>
              </Select>
            </div>
            <div className="space-y-2"><Label>Amount Received (₹)</Label><Input type="number" step="0.01" value={form.amount} onChange={(e)=>setForm({...form, amount: e.target.value})} required/></div>
            <div className="space-y-2">
              <Label>Payment Mode</Label>
              <Select value={form.payment_mode} onValueChange={(v: any)=>setForm({...form, payment_mode: v})}>
                <SelectTrigger><SelectValue/></SelectTrigger>
                <SelectContent>
                  <SelectItem value="cash">Cash</SelectItem>
                  <SelectItem value="bank">Bank</SelectItem>
                  <SelectItem value="upi">UPI</SelectItem>
                  <SelectItem value="cheque">Cheque</SelectItem>
                </SelectContent>
              </Select>
            </div>
            <div className="sm:col-span-2 space-y-2"><Label>Notes</Label><Input value={form.reference} onChange={(e)=>setForm({...form, reference: e.target.value})}/></div>
            <div className="sm:col-span-2"><Button type="submit" size="lg" className="w-full" disabled={create.isPending}>{create.isPending ? "Saving..." : "Record Receipt"}</Button></div>
          </form>
        </Card>
        <Card className="p-5 h-fit">
          <h3 className="font-semibold mb-3">Recent Collections</h3>
          <Table>
            <TableHeader><TableRow><TableHead>Party</TableHead><TableHead className="text-right">Amount</TableHead></TableRow></TableHeader>
            <TableBody>
              {(recent ?? []).map((c: any) => (
                <TableRow key={c.id}>
                  <TableCell className="text-xs"><div className="font-medium">{c.parties?.name}</div><div className="text-muted-foreground">{fmtDate(c.receipt_date)} · {c.collection_category ? COLLECTION_CAT_LABEL[c.collection_category] : 'N/A'}</div></TableCell>
                  <TableCell className="text-right font-mono tabular-nums text-xs">{inr(c.amount)}</TableCell>
                </TableRow>
              ))}
              {(!recent || recent.length === 0) && <TableRow><TableCell colSpan={2} className="text-center text-sm text-muted-foreground">No collections yet</TableCell></TableRow>}
            </TableBody>
          </Table>
        </Card>
      </div>
    </div>
  );
}
