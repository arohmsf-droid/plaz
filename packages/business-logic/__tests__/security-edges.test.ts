import { describe, expect, it } from 'vitest';
import {
  calculateRemainingCapacityBase,
  evaluateOfferReservation,
} from '../src';

describe('security & concurrency capacity edge cases (Migration 00013)', () => {
  it('simulates double-release guard so expired reservations cannot decrement twice', () => {
    let offerReserved = 2;
    const reservation = { id: 'res-1', status: 'reserved' as 'reserved' | 'expired', amount: 2 };

    const tryReleaseExpired = () => {
      if (reservation.status !== 'reserved') return 0; // Mirrors WHERE status = 'reserved'
      reservation.status = 'expired';
      offerReserved = Math.max(0, offerReserved - reservation.amount);
      return 1;
    };

    expect(tryReleaseExpired()).toBe(1);
    expect(offerReserved).toBe(0);
    // Second concurrent worker sees status = 'expired' -> no double decrement
    expect(tryReleaseExpired()).toBe(0);
    expect(offerReserved).toBe(0);
  });

  it('prevents concurrent overselling of the last remaining pack', () => {
    const offer = {
      status: 'open' as const,
      baseUnit: 'kg',
      totalCapacityBase: 1,
      reservedCapacityBase: 0.5,
      confirmedCapacityBase: 0,
      customerOrderDeadlineIso: '2099-12-31T23:59:59Z',
    };

    const first = evaluateOfferReservation(offer, {
      packSizeBase: 0.5,
      unitsRequested: 1,
      minOrderQty: 1,
      maxOrderQty: 5,
    });
    expect(first.allowed).toBe(true);

    const afterFirstReserve = { ...offer, reservedCapacityBase: 1 };
    const second = evaluateOfferReservation(afterFirstReserve, {
      packSizeBase: 0.5,
      unitsRequested: 1,
      minOrderQty: 1,
      maxOrderQty: 5,
    });
    expect(second.allowed).toBe(false);
    expect(calculateRemainingCapacityBase(afterFirstReserve)).toBe(0);
  });

  it('blocks reservation on closed, sold_out, or suspended offers', () => {
    for (const status of ['draft', 'sold_out', 'closed_deadline', 'cancelled', 'suspended'] as const) {
      const res = evaluateOfferReservation(
        {
          status,
          baseUnit: 'kg',
          totalCapacityBase: 10,
          reservedCapacityBase: 0,
          confirmedCapacityBase: 0,
          customerOrderDeadlineIso: '2099-12-31T23:59:59Z',
        },
        { packSizeBase: 0.5, unitsRequested: 1, minOrderQty: 1, maxOrderQty: 5 },
      );
      expect(res.allowed).toBe(false);
    }
  });
});
