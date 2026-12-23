'use client';

import { useState } from 'react';
import { otpCodeSchema } from '@plaz/validation';
import { OrderEvidenceUploader } from '@/components/OrderEvidenceUploader';

export default function PodPage() {
  const [otp, setOtp] = useState('');
  const [note, setNote] = useState('');
  const [msg, setMsg] = useState<string | null>(null);

  function submitPod() {
    const parsed = otpCodeSchema.safeParse(otp);
    if (!parsed.success) {
      setMsg(parsed.error.issues[0]?.message ?? 'Enter the 4–6 digit customer delivery OTP.');
      return;
    }
    setMsg(
      'OTP format validated via @plaz/validation. Completing delivery requires server-side OTP verification on the active assignment; upload the proof photo below into private bucket `order-evidence`.',
    );
  }

  return (
    <div className="space-y-6">
      <div className="plaz-panel max-w-xl space-y-4 p-6">
        <h1 className="text-lg font-semibold text-white">Proof of Delivery (POD)</h1>
        <input placeholder="4–6 digit customer OTP" value={otp} onChange={(e) => setOtp(e.target.value)} className="w-full rounded-lg border border-white/15 bg-plaz-navy-950/70 px-3 py-2 text-sm text-white" />
        <textarea placeholder="Optional delivery notes or failed-delivery reason" rows={3} value={note} onChange={(e) => setNote(e.target.value)} className="w-full rounded-lg border border-white/15 bg-plaz-navy-950/70 px-3 py-2 text-sm text-white" />
        <button type="button" onClick={submitPod} className="w-full rounded-lg bg-emerald-600 py-2.5 text-sm font-semibold text-white hover:bg-emerald-500">
          Validate Delivery OTP
        </button>
        {msg && <p className="text-xs text-sky-200">{msg}</p>}
      </div>
      <OrderEvidenceUploader defaultStage="delivery_pod" title="Upload Proof of Delivery Photo" />
    </div>
  );
}
