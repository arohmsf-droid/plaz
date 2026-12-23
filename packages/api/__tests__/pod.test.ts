import { describe, expect, it, vi } from 'vitest';
import type { SupabaseClient } from '@supabase/supabase-js';
import {
  adminResolveDeliveryComplaint,
  customerReportDeliveryIssue,
  customerSetDeliveryAuthorisation,
  submitDeliveryPod,
} from '../src/pod';

describe('Drop-and-Go POD API guards', () => {
  it('rejects customer authorisation when any acknowledgement is missing', async () => {
    const rpc = vi.fn();
    const res = await customerSetDeliveryAuthorisation({ rpc } as unknown as SupabaseClient, {
      orderId: 'o1',
      dropLocation: 'Front gate milk box',
      ackLeaveParcel: true,
      ackNoWait: true,
      ackNotifyAfter: true,
      ackAccessibleLocation: true,
      ackUnattendedRisks: false,
    });
    expect(res.error).toMatch(/5 Drop-and-Go acknowledgements/);
    expect(rpc).not.toHaveBeenCalled();
  });

  it('rejects POD submission with invalid GPS coordinates', async () => {
    const rpc = vi.fn();
    const res = await submitDeliveryPod({ rpc } as unknown as SupabaseClient, {
      shipmentId: 's1',
      evidenceId: 'e1',
      gpsLatitude: 95,
      gpsLongitude: 77.59,
    });
    expect(res.error).toMatch(/Valid GPS/);
    expect(rpc).not.toHaveBeenCalled();
  });

  it('rejects short complaint descriptions and short admin resolution notes', async () => {
    const rpc = vi.fn();
    const cRes = await customerReportDeliveryIssue(
      { rpc } as unknown as SupabaseClient,
      'o1',
      'parcel_not_received',
      'no',
    );
    expect(cRes.error).toMatch(/min 5/);

    const aRes = await adminResolveDeliveryComplaint(
      { rpc } as unknown as SupabaseClient,
      'c1',
      'resolved',
      'short',
    );
    expect(aRes.error).toMatch(/min 10/);
    expect(rpc).not.toHaveBeenCalled();
  });
});
