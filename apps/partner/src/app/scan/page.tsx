'use client';

import { useState, type FormEvent } from 'react';
import { QrCode } from 'lucide-react';
import type { DeliveryAssignmentType } from '@plaz/types';
import { custodyScanSchema, type CustodyScanInput } from '@plaz/validation';

export default function CustodyScanPage() {
  const [code, setCode] = useState('');
  const [stage, setStage] = useState<CustodyScanInput['stage']>('pickup');
  const [assignmentType] = useState<DeliveryAssignmentType>('pickup');
  const [msg, setMsg] = useState<string | null>(null);

  function onScan(e: FormEvent) {
    e.preventDefault();
    const parsed = custodyScanSchema.safeParse({ trackingNumber: code, stage });
    if (!parsed.success) {
      setMsg(parsed.error.issues[0]?.message ?? 'Invalid custody scan.');
      return;
    }
    setMsg(`Validated ${assignmentType} scan "${parsed.data.trackingNumber}" at stage "${parsed.data.stage}". Connect Supabase Cloud to persist to public.logistics_shipments / public.delivery_assignments.`);
    setCode('');
  }

  return (
    <div className="plaz-panel max-w-xl space-y-4 p-6">
      <div className="flex items-center gap-2 text-base font-semibold text-white">
        <QrCode className="h-5 w-5 text-amber-300" />
        <span>QR / Barcode Custody Transfer Scan</span>
      </div>
      <form onSubmit={onScan} className="space-y-3">
        <select value={stage} onChange={(e) => setStage(e.target.value as CustodyScanInput['stage'])} className="w-full rounded-lg border border-white/15 bg-plaz-navy-950/70 px-3 py-2 text-sm text-white">
          <option value="pickup">Seller Pickup</option>
          <option value="origin_hub_received">Origin Hub Receiving</option>
          <option value="sorted_dispatched">Sorted &amp; Dispatched</option>
          <option value="dest_hub_received">Destination Hub Receiving</option>
          <option value="out_for_delivery">Out for Delivery</option>
        </select>
        <input
          placeholder="Scan or type shipment tracking number"
          value={code}
          onChange={(e) => setCode(e.target.value)}
          className="w-full rounded-lg border border-white/15 bg-plaz-navy-950/70 px-3 py-2.5 text-sm text-white"
        />
        <button type="submit" className="w-full rounded-lg bg-amber-600 py-2.5 text-sm font-semibold text-white hover:bg-amber-500">
          Record Custody Scan
        </button>
      </form>
      {msg && <p className="text-xs text-sky-200">{msg}</p>}
    </div>
  );
}
