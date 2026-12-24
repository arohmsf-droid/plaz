import React from 'react';
import {
  ActivityIndicator,
  StyleSheet,
  Text,
  TextInput,
  TouchableOpacity,
  View,
} from 'react-native';
import { deliveryTheme } from '../theme';
import {
  DELIVERY_EXCEPTION_CATEGORIES,
  formatInr,
  formatShortDate,
  humanizeStatus,
} from '../lib/operations';
import type {
  AssignmentRow,
  DeliveryExceptionCategory,
  ShipmentRow,
} from '../types';

export function ShipmentStatusBadge({ status }: { status: string }) {
  const isSuccess = status === 'delivered' || status === 'completed';
  const isWarn =
    status === 'exception' || status === 'returned' || status === 'failed' || status === 'cancelled';
  const isInfo =
    status === 'out_for_delivery' || status === 'in_transit' || status === 'picked_up';

  const bg = isSuccess
    ? 'rgba(16,185,129,0.18)'
    : isWarn
      ? 'rgba(244,63,94,0.18)'
      : isInfo
        ? 'rgba(56,189,248,0.18)'
        : 'rgba(148,163,184,0.18)';
  const fg = isSuccess ? '#6EE7B7' : isWarn ? '#FDA4AF' : isInfo ? '#7DD3FC' : '#CBD5E1';

  return (
    <View style={[styles.badge, { backgroundColor: bg, borderColor: fg }]}>
      <Text style={[styles.badgeText, { color: fg }]}>{humanizeStatus(status)}</Text>
    </View>
  );
}

export function PartnerLockoutBanner({ message }: { message: string }) {
  return (
    <View style={styles.lockoutBox}>
      <Text style={styles.lockoutTitle}>Operational Access Restricted</Text>
      <Text style={styles.lockoutText}>{message}</Text>
    </View>
  );
}

export function OfflineStatusIndicator({
  queuedCount,
  lastError,
  onRetry,
}: {
  queuedCount: number;
  lastError: string | null;
  onRetry?: () => void;
}) {
  if (queuedCount === 0 && !lastError) return null;
  return (
    <View style={styles.offlineBox}>
      <Text style={styles.offlineText}>
        {queuedCount > 0
          ? `${queuedCount} queued action(s) awaiting safe server-verified retry.`
          : 'Network error detected — pull down to refresh before retrying.'}
      </Text>
      {onRetry && queuedCount > 0 && (
        <TouchableOpacity style={styles.smallBtn} onPress={onRetry}>
          <Text style={styles.smallBtnText}>Retry</Text>
        </TouchableOpacity>
      )}
    </View>
  );
}

export function LoadingState({ label = 'Loading...' }: { label?: string }) {
  return (
    <View style={styles.centerBox}>
      <ActivityIndicator color={deliveryTheme.primary} />
      <Text style={styles.mutedText}>{label}</Text>
    </View>
  );
}

export function EmptyState({ title, subtitle }: { title: string; subtitle: string }) {
  return (
    <View style={styles.emptyBox}>
      <Text style={styles.emptyTitle}>{title}</Text>
      <Text style={styles.mutedText}>{subtitle}</Text>
    </View>
  );
}

export function ShipmentCard({
  shipment,
  children,
}: {
  shipment: ShipmentRow;
  children?: React.ReactNode;
}) {
  return (
    <View style={styles.itemCard}>
      <View style={styles.rowBetween}>
        <Text style={styles.itemTitle}>{shipment.tracking_number}</Text>
        <ShipmentStatusBadge status={shipment.status} />
      </View>
      <Text style={styles.mutedText}>
        Order: {shipment.order_id.slice(0, 8)} · Weight: {Number(shipment.actual_weight_kg ?? 0).toFixed(2)} kg
      </Text>
      <Text style={styles.mutedText}>
        Scope: {humanizeStatus(shipment.scope)} · Created: {formatShortDate(shipment.created_at)}
      </Text>
      {children}
    </View>
  );
}

export function DeliveryTaskCard({
  assignment,
  shipment,
  children,
}: {
  assignment: AssignmentRow;
  shipment?: ShipmentRow;
  children?: React.ReactNode;
}) {
  return (
    <View style={styles.itemCard}>
      <View style={styles.rowBetween}>
        <Text style={styles.itemTitle}>
          {shipment ? shipment.tracking_number : `Shipment ${assignment.shipment_id.slice(0, 8)}`}
        </Text>
        <ShipmentStatusBadge status={assignment.status} />
      </View>
      <Text style={styles.mutedText}>
        Task: {humanizeStatus(assignment.assignment_type)} · Payout: {formatInr(assignment.partner_payout_inr)}
      </Text>
      {shipment && (
        <Text style={styles.mutedText}>
          Shipment status: {humanizeStatus(shipment.status)}
        </Text>
      )}
      {assignment.notes && <Text style={styles.noteText}>Note: {assignment.notes}</Text>}
      {children}
    </View>
  );
}

export function LocationPermissionCard({
  latitude,
  longitude,
  warning,
  error,
  onLatitudeChange,
  onLongitudeChange,
}: {
  latitude: string;
  longitude: string;
  warning?: string;
  error?: string;
  onLatitudeChange: (v: string) => void;
  onLongitudeChange: (v: string) => void;
}) {
  return (
    <View style={styles.subCard}>
      <Text style={styles.subTitle}>GPS Evidence (Explicit — No Fallback Coords)</Text>
      <Text style={styles.mutedText}>
        Device GPS auto-capture requires the native Android/EAS dev build (INFRA-04). Enter
        verified coordinates below; blank or invalid values block POD submission.
      </Text>
      <View style={styles.rowGap}>
        <TextInput
          style={[styles.input, styles.flex1]}
          keyboardType="numeric"
          placeholder="Latitude (-90..90)"
          placeholderTextColor={deliveryTheme.muted}
          value={latitude}
          onChangeText={onLatitudeChange}
        />
        <TextInput
          style={[styles.input, styles.flex1]}
          keyboardType="numeric"
          placeholder="Longitude (-180..180)"
          placeholderTextColor={deliveryTheme.muted}
          value={longitude}
          onChangeText={onLongitudeChange}
        />
      </View>
      {warning && <Text style={styles.warnText}>{warning}</Text>}
      {error && <Text style={styles.errText}>{error}</Text>}
    </View>
  );
}

export function ExceptionForm({
  category,
  note,
  submitting,
  onCategoryChange,
  onNoteChange,
  onSubmit,
  onCancel,
}: {
  category: DeliveryExceptionCategory | null;
  note: string;
  submitting: boolean;
  onCategoryChange: (c: DeliveryExceptionCategory) => void;
  onNoteChange: (t: string) => void;
  onSubmit: () => void;
  onCancel: () => void;
}) {
  return (
    <View style={styles.subCard}>
      <Text style={styles.subTitle}>Report Delivery Exception</Text>
      <View style={styles.chipWrap}>
        {DELIVERY_EXCEPTION_CATEGORIES.map((c) => {
          const active = category === c.key;
          return (
            <TouchableOpacity
              key={c.key}
              style={[styles.chip, active && styles.chipActive]}
              onPress={() => onCategoryChange(c.key)}
            >
              <Text style={[styles.chipText, active && styles.chipTextActive]}>{c.label}</Text>
            </TouchableOpacity>
          );
        })}
      </View>
      <TextInput
        style={[styles.input, styles.textArea]}
        multiline
        placeholder="Describe issue clearly (minimum 5 characters)..."
        placeholderTextColor={deliveryTheme.muted}
        value={note}
        onChangeText={onNoteChange}
      />
      <View style={styles.rowGap}>
        <TouchableOpacity
          style={[styles.dangerBtn, styles.flex1]}
          disabled={submitting}
          onPress={onSubmit}
        >
          <Text style={styles.btnText}>{submitting ? 'Submitting...' : 'Submit Exception'}</Text>
        </TouchableOpacity>
        <TouchableOpacity style={styles.secondaryBtn} disabled={submitting} onPress={onCancel}>
          <Text style={styles.secondaryBtnText}>Cancel</Text>
        </TouchableOpacity>
      </View>
    </View>
  );
}

const styles = StyleSheet.create({
  badge: {
    borderWidth: 1,
    borderRadius: 999,
    paddingHorizontal: 8,
    paddingVertical: 2,
  },
  badgeText: { fontSize: 10, fontWeight: '700' },
  lockoutBox: {
    backgroundColor: 'rgba(244,63,94,0.14)',
    borderWidth: 1,
    borderColor: 'rgba(244,63,94,0.45)',
    borderRadius: 12,
    padding: 12,
    gap: 4,
  },
  lockoutTitle: { color: '#FDA4AF', fontSize: 13, fontWeight: '700' },
  lockoutText: { color: '#FECDD3', fontSize: 12, lineHeight: 18 },
  offlineBox: {
    backgroundColor: 'rgba(245,158,11,0.14)',
    borderWidth: 1,
    borderColor: 'rgba(245,158,11,0.45)',
    borderRadius: 12,
    padding: 10,
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
    gap: 8,
  },
  offlineText: { color: '#FDE68A', fontSize: 12, flex: 1 },
  smallBtn: {
    backgroundColor: deliveryTheme.primary,
    borderRadius: 8,
    paddingHorizontal: 10,
    paddingVertical: 6,
  },
  smallBtnText: { color: '#fff', fontSize: 11, fontWeight: '700' },
  centerBox: { paddingVertical: 16, alignItems: 'center', gap: 6 },
  emptyBox: { paddingVertical: 14, alignItems: 'center', gap: 4 },
  emptyTitle: { color: deliveryTheme.text, fontSize: 13, fontWeight: '700' },
  itemCard: {
    backgroundColor: deliveryTheme.bg,
    borderWidth: 1,
    borderColor: deliveryTheme.border,
    borderRadius: 12,
    padding: 12,
    gap: 6,
  },
  subCard: {
    backgroundColor: deliveryTheme.bg,
    borderWidth: 1,
    borderColor: deliveryTheme.border,
    borderRadius: 12,
    padding: 12,
    gap: 8,
  },
  subTitle: { color: deliveryTheme.text, fontSize: 13, fontWeight: '700' },
  rowBetween: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
    gap: 8,
  },
  rowGap: { flexDirection: 'row', gap: 8 },
  flex1: { flex: 1 },
  itemTitle: { color: deliveryTheme.text, fontSize: 13, fontWeight: '700' },
  mutedText: { color: deliveryTheme.muted, fontSize: 12, lineHeight: 17 },
  noteText: { color: deliveryTheme.sky, fontSize: 11 },
  warnText: { color: '#FDE68A', fontSize: 11 },
  errText: { color: '#FDA4AF', fontSize: 11 },
  input: {
    borderWidth: 1,
    borderColor: deliveryTheme.border,
    backgroundColor: deliveryTheme.surface,
    color: deliveryTheme.text,
    borderRadius: 8,
    paddingHorizontal: 10,
    paddingVertical: 8,
    fontSize: 12,
  },
  textArea: { minHeight: 68, textAlignVertical: 'top' },
  chipWrap: { flexDirection: 'row', flexWrap: 'wrap', gap: 6 },
  chip: {
    borderWidth: 1,
    borderColor: deliveryTheme.border,
    borderRadius: 999,
    paddingHorizontal: 9,
    paddingVertical: 4,
    backgroundColor: deliveryTheme.surface,
  },
  chipActive: {
    borderColor: deliveryTheme.primary,
    backgroundColor: 'rgba(37,99,235,0.28)',
  },
  chipText: { color: deliveryTheme.muted, fontSize: 10, fontWeight: '600' },
  chipTextActive: { color: '#fff' },
  dangerBtn: {
    backgroundColor: '#BE123C',
    borderRadius: 8,
    paddingVertical: 10,
    alignItems: 'center',
  },
  secondaryBtn: {
    borderWidth: 1,
    borderColor: deliveryTheme.border,
    borderRadius: 8,
    paddingHorizontal: 14,
    paddingVertical: 10,
    alignItems: 'center',
  },
  secondaryBtnText: { color: deliveryTheme.text, fontSize: 12, fontWeight: '600' },
  btnText: { color: '#fff', fontSize: 12, fontWeight: '700' },
});
