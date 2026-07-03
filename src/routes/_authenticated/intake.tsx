import { createFileRoute } from "@tanstack/react-router";
import { useState } from "react";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { supabase } from "@/integrations/supabase/client";
import { PageHeader } from "@/components/page-header";
import { Card } from "@/components/ui/card";
import { Input } from "@/components/ui/input";
import { Label } from "@/components/ui/label";
import { Button } from "@/components/ui/button";
import { Textarea } from "@/components/ui/textarea";
import { Select, SelectContent, SelectItem, SelectTrigger, SelectValue } from "@/components/ui/select";
import { Tabs, TabsContent, TabsList, TabsTrigger } from "@/components/ui/tabs";
import { toast } from "sonner";
import { qtl, fmtDate } from "@/lib/format";
import { GodownPhotoInput } from "@/components/godown-photo-input";

export const Route = createFileRoute("/_authenticated/intake")({
  head: () => ({ meta: [{ title: "Paddy Intake — Rice Mill Ops" }] }),
  component: Intake,
});

function Intake() {
  const qc = useQueryClient();
  const activeRole = typeof window !== "undefined" ? localStorage.getItem("mill.activeRole") : null;
  const showAmountRate = activeRole === "owner";
  const [form, setForm] = useState({
    intake_date: new Date().toISOString().slice(0,10),
    truck_number: "",
    owner_type: "private" as "private"|"government",
    owner_party_id: "",
    owner_name: "",
    govt_centre_id: "",
    variety: "",
    gross: "",
    moisture: "",
    storage_choice: "stored" as "stored"|"drying"|"direct_production",
    location: "",
    remarks: "",
    storage_image_url: null as string | null,
  });

  const [pendingComplete, setPendingComplete] = useState<any>(null);
  const [completeForm, setCompleteForm] = useState({
    bag_size: "" as "" | "40kg" | "70kg",
    number_of_bags: "",
    tare: "0",
    deduction: "0",
    rate: "",
    amount: "",
    remarks: "",
  });

  const { data: agencies } = useQuery({
    queryKey: ["govt-agencies"],
    queryFn: async () => (await supabase.from("govt_agencies").select("*").order("name")).data ?? [],
  });
  const { data: parties } = useQuery({
    queryKey: ["parties"],
    queryFn: async () => (await supabase.from("parties").select("*").order("name")).data ?? [],
  });
  const [ownerSearch, setOwnerSearch] = useState("");
  const { data: recent } = useQuery({
    queryKey: ["recent-intakes"],
    queryFn: async () => (await supabase.from("paddy_intakes").select("*, paddy_batches(batch_number, owner_name)").not('net_quantity_qtl','eq',0).order("created_at",{ascending:false}).limit(10)).data ?? [],
  });

  const { data: pendingIntakes = [] } = useQuery({
    queryKey: ["pending-unloads"],
    queryFn: async () => {
      // Consider an intake pending if net_quantity_qtl is 0 or NULL (not yet completed)
      const res = await supabase.from("paddy_intakes").select("id, intake_date, truck_number, gross_weight_qtl, moisture_pct, remarks, batch_id, paddy_batches(batch_number, owner_name, owner_type, variety, storage_choice, status, govt_agency_id)").or('net_quantity_qtl.eq.0,net_quantity_qtl.is.null').order("created_at", { ascending: false });
      if (res.error) {
        console.error('pending-unloads query error:', res.error);
        return [];
      }
      console.debug('pending-unloads data:', res.data);
      return res.data ?? [];
    },
  });

  const net = (+form.gross || 0);
  const pendingNet = pendingComplete ? Math.max(0, (+pendingComplete.gross_weight_qtl || 0) - (+completeForm.tare || 0) - (+completeForm.deduction || 0)) : 0;
  const computedAmount = pendingNet * (+completeForm.rate || 0);

  const create = useMutation({
    mutationFn: async () => {
      if (form.owner_type !== "government" && !form.owner_party_id) throw new Error("Select owner party");
      if (form.owner_type === "government" && !form.govt_centre_id) throw new Error("Select government centre");
      if (net <= 0) throw new Error("Gross weight must be positive");
      const ownerParty = parties?.find((p: any) => p.id === form.owner_party_id);
      const ownerName = form.owner_type === "government"
        ? ((agencies ?? []).find((a: any) => a.id === form.govt_centre_id)?.name.replace(/^Paddy - /, "") || form.owner_name)
        : ownerParty?.name || form.owner_name;
      if (form.owner_type !== "government" && !ownerName) throw new Error("Owner name required");
      const { data: bn, error: bnErr } = await supabase.rpc("next_batch_number");
      if (bnErr) throw bnErr;
      const batchNumber = (bn as any) && (typeof bn === "string" ? bn : Array.isArray(bn) ? bn[0] : (bn as any).next_batch_number || null);
      if (!batchNumber) throw new Error("Failed to generate batch number from the database");

      const { data: batch, error: be } = await supabase.from("paddy_batches").insert({
        batch_number: batchNumber,
        owner_type: form.owner_type,
        owner_party_id: form.owner_type === "private" ? form.owner_party_id : null,
        owner_name: ownerName,
        govt_agency_id: form.owner_type === "government" ? (form.govt_centre_id || null) : null,
        variety: form.variety || null,
        net_quantity_qtl: 0,
        remaining_qtl: 0,
        moisture_pct: form.moisture ? +form.moisture : null,
        storage_choice: form.storage_choice,
        location: form.location || null,
        storage_image_url: form.storage_choice === "stored" ? form.storage_image_url : null,
        status: form.storage_choice === "drying" ? "drying" : "available",
      }).select().single();
      if (be) throw be;
      const { error: ie } = await supabase.from("paddy_intakes").insert({
        batch_id: batch.id,
        intake_date: form.intake_date,
        truck_number: form.truck_number || null,
        gross_weight_qtl: +form.gross,
        tare_weight_qtl: 0,
        deduction_qtl: 0,
        net_quantity_qtl: 0,
        moisture_pct: form.moisture ? +form.moisture : null,
        remarks: form.remarks || null,
      });
      if (ie) throw ie;
      return batch;
    },
    onSuccess: (b) => {
      toast.success(`Batch ${b.batch_number} issued to unload`);
      qc.invalidateQueries();
      setForm({ ...form, truck_number: "", owner_party_id: "", owner_name: "", govt_centre_id: "", variety: "", gross: "", moisture: "", location: "", remarks: "", storage_image_url: null });
    },
    onError: (e: any) => toast.error(e.message),
  });

  const completeUnload = useMutation({
    mutationFn: async () => {
      if (!pendingComplete) throw new Error("Select a pending unload to complete");
      const tare = +completeForm.tare || 0;
      const deduction = +completeForm.deduction || 0;
      const netQty = Math.max(0, (+pendingComplete.gross_weight_qtl || 0) - tare - deduction);
      const batchUpdates: any = {
        net_quantity_qtl: netQty,
        remaining_qtl: netQty,
      };
      const { error: be } = await supabase.from("paddy_batches").update(batchUpdates).eq("id", pendingComplete.batch_id);
      if (be) throw be;
      const { error: ie } = await supabase.from("paddy_intakes").update({
        tare_weight_qtl: tare,
        deduction_qtl: deduction,
        net_quantity_qtl: netQty,
        bag_size: completeForm.bag_size || null,
        number_of_bags: completeForm.number_of_bags ? +completeForm.number_of_bags : null,
        remarks: completeForm.remarks || null,
      }).eq("id", pendingComplete.id);
      if (ie) throw ie;
      return pendingComplete;
    },
    onSuccess: () => {
      toast.success("Unload completed and intake updated");
      qc.invalidateQueries();
      // Ensure pending unloads list refreshes immediately
      try { qc.invalidateQueries(["pending-unloads"]); } catch (e) {}
      try { qc.invalidateQueries(["recent-intakes"]); } catch (e) {}
      setPendingComplete(null);
      setCompleteForm({ bag_size: "", number_of_bags: "", tare: "0", deduction: "0", rate: "", amount: "", remarks: "" });
    },
    onError: (e: any) => toast.error(e.message),
  });

  return (
    <div className="max-w-6xl mx-auto">
      <PageHeader title="Paddy Intake" description="Record incoming paddy — issue to unload first, then complete intake after unloading." />
      <Tabs defaultValue="new" className="space-y-4">
        <TabsList className="flex flex-wrap gap-4 justify-start">
          <TabsTrigger value="new">New Paddy Intake</TabsTrigger>
          <TabsTrigger value="pending">Pending Unloads</TabsTrigger>
          <TabsTrigger value="recent">Recent Intake</TabsTrigger>
        </TabsList>

        <div className="space-y-6">
          <TabsContent value="new" className="space-y-6">
            <Card className="p-6">
              <form onSubmit={(e) => { e.preventDefault(); create.mutate(); }} className="grid sm:grid-cols-4 gap-2">
                <div className="space-y-1"><Label>Date</Label><Input type="date" value={form.intake_date} onChange={(e)=>setForm({...form, intake_date: e.target.value})}/></div>
                <div className="space-y-1"><Label>Truck Number</Label><Input value={form.truck_number} onChange={(e)=>setForm({...form, truck_number: e.target.value})} placeholder="MH-12-AB-1234"/></div>
                <div className="space-y-1"><Label>Owner Type</Label><Select value={form.owner_type} onValueChange={(v: any)=>setForm({...form, owner_type: v, govt_centre_id: v === "government" ? form.govt_centre_id : "", owner_party_id: v === "private" ? form.owner_party_id : ""})}><SelectTrigger><SelectValue/></SelectTrigger><SelectContent><SelectItem value="private">Private</SelectItem><SelectItem value="government">Government</SelectItem></SelectContent></Select></div>
                {form.owner_type !== "government" && (
                  <div className="space-y-1"><Label>Owner Party</Label><Select value={form.owner_party_id} onValueChange={(v: any)=>setForm({...form, owner_party_id: v})}><SelectTrigger><SelectValue placeholder="Select owner party"/></SelectTrigger><SelectContent><div className="px-2 pb-2"><Input autoFocus placeholder="Search owner parties..." value={ownerSearch} onChange={(e) => setOwnerSearch(e.target.value)} className="w-full"/></div>{(parties ?? []).filter((p: any) => p.party_category !== "government" && (p.name.toLowerCase().includes(ownerSearch.toLowerCase()) || p.party_category.toLowerCase().includes(ownerSearch.toLowerCase()))).map((p: any) => <SelectItem key={p.id} value={p.id}>{p.name}</SelectItem>)}</SelectContent></Select></div>
                )}
                {form.owner_type === "government" && (
                  <div className="space-y-1"><Label>Government Centre</Label><Select value={form.govt_centre_id} onValueChange={(v)=>setForm({...form, govt_centre_id: v})}><SelectTrigger><SelectValue placeholder="Select government centre"/></SelectTrigger><SelectContent>{(agencies ?? []).filter((a: any) => a.name?.startsWith("Paddy - ")).map((a: any) => <SelectItem key={a.id} value={a.id}>{a.name.replace(/^Paddy - /, "")}</SelectItem>)}</SelectContent></Select></div>
                )}
                <div className="space-y-1"><Label>Variety</Label><Input value={form.variety} onChange={(e)=>setForm({...form, variety: e.target.value})}/></div>
                <div className="space-y-1"><Label>Moisture %</Label><Input type="number" step="0.01" value={form.moisture} onChange={(e)=>setForm({...form, moisture: e.target.value})}/></div>
                <div className="space-y-1"><Label>Storage Decision</Label><Select value={form.storage_choice} onValueChange={(v: any)=>setForm({...form, storage_choice: v})}><SelectTrigger><SelectValue/></SelectTrigger><SelectContent><SelectItem value="stored">Stored Directly</SelectItem><SelectItem value="drying">Sent For Drying</SelectItem><SelectItem value="direct_production">Direct To Production</SelectItem></SelectContent></Select></div>
                <div className="space-y-1"><Label>{form.storage_choice === "drying" ? "Drying Yard" : "Godown / Location"}</Label><Input value={form.location} onChange={(e)=>setForm({...form, location: e.target.value})}/></div>
                <div className="space-y-1"><Label>Gross Weight (qtl)</Label><Input type="number" step="0.001" value={form.gross} onChange={(e)=>setForm({...form, gross: e.target.value})} required/></div>
                {form.storage_choice === "stored" ? (
                  <div className="sm:col-span-4 grid sm:grid-cols-2 gap-2">
                    <div className="space-y-1"><GodownPhotoInput value={form.storage_image_url} onChange={(p) => setForm({ ...form, storage_image_url: p })} label="Godown Storage Photo (optional) — upload or take a photo" folder="intake" /></div>
                    <div className="space-y-1"><Label>Remarks</Label><Textarea value={form.remarks} onChange={(e)=>setForm({...form, remarks: e.target.value})}/></div>
                  </div>
                ) : (
                  <div className="sm:col-span-4 space-y-1"><Label>Remarks</Label><Textarea value={form.remarks} onChange={(e)=>setForm({...form, remarks: e.target.value})}/></div>
                )}
                <div className="sm:col-span-4"><Button type="submit" disabled={create.isPending} className="w-full" size="lg">{create.isPending ? "Saving..." : "Issue to Unload"}</Button></div>
              </form>
            </Card>
          </TabsContent>

          <TabsContent value="pending" className="space-y-4">
            <Card className="p-5">
              {(pendingIntakes ?? []).map((item: any) => {
                const isOpen = pendingComplete?.id === item.id;
                return (
                  <div key={item.id} className="rounded-lg border border-border p-3 mb-3">
                    <div className="flex items-center justify-between gap-3">
                      <div>
                        <div className="font-medium">Batch {item.paddy_batches?.batch_number}</div>
                        <div className="text-xs text-muted-foreground">{item.paddy_batches?.owner_name}</div>
                      </div>
                      <Button size="sm" variant="outline" onClick={() => {
                        if (isOpen) {
                          setPendingComplete(null);
                          return;
                        }
                        setPendingComplete(item);
                        setCompleteForm({
                          bag_size: "",
                          number_of_bags: "",
                          tare: "0",
                          deduction: "0",
                          rate: "",
                          amount: "",
                          remarks: item.remarks || "",
                        });
                      }}>{isOpen ? "Hide" : "Complete"}</Button>
                    </div>
                    <div className="text-xs text-muted-foreground mt-2">Gross {qtl(item.gross_weight_qtl)} qtl · Moisture {item.moisture_pct ?? "—"}%</div>
                    {isOpen && (
                      <div className="rounded-lg border border-border p-4 mt-4 bg-background">
                        <div className="text-sm font-semibold mb-3">Complete Unload for {item.paddy_batches?.batch_number}</div>
                        <div className="grid sm:grid-cols-2 gap-3">
                          <div className="space-y-2">
                            <Label>Bag Size</Label>
                            <Select value={completeForm.bag_size} onValueChange={(v: any) => setCompleteForm({ ...completeForm, bag_size: v })}>
                              <SelectTrigger><SelectValue placeholder="Select bag size"/></SelectTrigger>
                              <SelectContent>
                                <SelectItem value="40kg">40 kg</SelectItem>
                                <SelectItem value="70kg">70 kg</SelectItem>
                              </SelectContent>
                            </Select>
                          </div>
                          <div className="space-y-2">
                            <Label>Number of Bags</Label>
                            <Input type="number" step="1" value={completeForm.number_of_bags} onChange={(e) => setCompleteForm({ ...completeForm, number_of_bags: e.target.value })} />
                          </div>
                          <div className="space-y-2">
                            <Label>Tare Weight (qtl)</Label>
                            <Input type="number" step="0.001" value={completeForm.tare} onChange={(e) => setCompleteForm({ ...completeForm, tare: e.target.value })} />
                          </div>
                          <div className="space-y-2">
                            <Label>Deduction (qtl)</Label>
                            <Input type="number" step="0.001" value={completeForm.deduction} onChange={(e) => setCompleteForm({ ...completeForm, deduction: e.target.value })} />
                          </div>
                          <div className="space-y-2">
                            <Label>Net Quantity</Label>
                            <div className="h-10 rounded-md border bg-muted px-3 flex items-center font-mono tabular-nums">{qtl(pendingNet)}</div>
                          </div>
                          {showAmountRate && (
                            <>
                              <div className="space-y-2">
                                <Label>Rate (₹/qtl)</Label>
                                <Input type="number" step="0.01" value={completeForm.rate} onChange={(e) => setCompleteForm({ ...completeForm, rate: e.target.value, amount: "" })} />
                              </div>
                              <div className="space-y-2 sm:col-span-2">
                                <Label>Amount (₹)</Label>
                                <Input type="number" step="0.01" value={completeForm.amount === "" ? (computedAmount ? fmtAmount(computedAmount, 2) : "") : completeForm.amount} onChange={(e) => setCompleteForm({ ...completeForm, amount: e.target.value })} />
                              </div>
                            </>
                          )}
                          <div className="space-y-2 sm:col-span-2"><Label>Remarks</Label><Textarea value={completeForm.remarks} onChange={(e) => setCompleteForm({ ...completeForm, remarks: e.target.value })} /></div>
                        </div>
                        <div className="flex flex-wrap gap-2 mt-4">
                          <Button size="sm" onClick={() => completeUnload.mutate()} disabled={completeUnload.isPending}>{completeUnload.isPending ? "Saving..." : "Save Unload"}</Button>
                          <Button size="sm" variant="outline" onClick={() => setPendingComplete(null)}>Cancel</Button>
                        </div>
                      </div>
                    )}
                  </div>
                );
              })}
              {pendingIntakes.length === 0 && <div className="text-sm text-muted-foreground">No batches pending unload.</div>}
            </Card>
          </TabsContent>

          <TabsContent value="recent" className="space-y-4">
            <Card className="p-5">
              {(recent ?? []).map((r: any) => (
                <div key={r.id} className="text-sm border-b border-border pb-2 last:border-0">
                  <div className="font-mono text-xs text-primary">{r.paddy_batches?.batch_number}</div>
                  <div className="flex justify-between"><span className="truncate">{r.paddy_batches?.owner_name}</span><span className="font-mono tabular-nums shrink-0 ml-2">{qtl(r.net_quantity_qtl)}</span></div>
                  <div className="text-xs text-muted-foreground">{fmtDate(r.intake_date)} · {r.truck_number || "—"}</div>
                </div>
              ))}
              {(!recent || recent.length === 0) && <p className="text-sm text-muted-foreground">No intakes yet.</p>}
            </Card>
          </TabsContent>
        </div>
      </Tabs>
    </div>
  );
}
