import { createFileRoute } from "@tanstack/react-router";
import { PageHeader } from "@/components/page-header";
import { PartyDetailsPanel } from "@/components/party-details";

export const Route = createFileRoute("/_authenticated/parties")({
  head: () => ({ meta: [{ title: "Parties — Rice Mill Ops" }] }),
  component: Parties,
});

function Parties() {
  return (
    <div className="max-w-7xl mx-auto">
      <PageHeader title="Parties" description="View every party and explore all records linked to their activity." />
      <PartyDetailsPanel />
    </div>
  );
}
