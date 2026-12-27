import React from 'react';
import {
  ActivityIndicator,
  Image,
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
  GpsCoordinates,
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
  online,
  sessionExpired,
  queuedCount,
  lastError,
  onRetry,
  onReSignIn,
}: {
  online: boolean;
  sessionExpired?: boolean;
  queuedCount: number;
  lastError: string | null;
  onRetry?: () => void;
  onReSignIn?: () => void;
}) {
  if (sessionExpired) {
    return (
      <View style={styles.lockoutBox}>
        <Text style={styles.lockoutTitle}>Session Expired</Text>
        <Text style={styles.lockoutText}>
          Your authentication session expired. Sign in again before retrying queued actions.
        </Text>
        {onReSignIn && (
          <TouchableOpacity style={styles.smallBtn} onPress={onReSignIn}>
            <Text style={styles.smallBtnText}>Sign In Again</Text>
          </TouchableOpacity>
        )}
      </View>
    );
  }
  if (online && queuedCount === 0 && !lastError) return null;
  return (
    <View style={styles.offlineBox}>
      <Text style={styles.offlineText}>
        {!online
          ? `Offline — showing last loaded data.${queuedCount > 0 ? ` ${queuedCount} action(s) queued.` : ''}`
          : queuedCount > 0
            ? `${queuedCount} queued action(s) awaiting safe server-verified retry.`
            : 'Network error detected — pull down to refresh before retrying.'}
      </Text>
      {online && onRetry && queuedCount > 0 && (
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
  coords,
  capturing,
  warning,
  error,
  onCapture,
}: {
  coords: GpsCoordinates | null;
  capturing: boolean;
  warning?: string;
  error?: string;
  onCapture: () => void;
}) {
  return (
    <View style={styles.subCard}>
      <Text style={styles.subTitle}>Device GPS Evidence (Fresh Capture Required)</Text>
      <Text style={styles.mutedText}>
        Captures live coordinates from the Android device. Permission denial or unavailable GPS
        blocks POD submission — coordinates are never fabricated or silently reused.
      </Text>
      <TouchableOpacity
        style={styles.gpsBtn}
        disabled={capturing}
        onPress={onCapture}
      >
        <Text style={styles.btnText}>
          {capturing ? 'Capturing GPS...' : coords ? 'Re-capture Fresh GPS' : 'Capture Device GPS'}
        </Text>
      </TouchableOpacity>
      {coords && (
        <Text style={styles.noteText}>
          Lat: {coords.latitude.toFixed(6)} · Lng: {coords.longitude.toFixed(6)}
          {coords.accuracyMeters !== undefined ? ` · Accuracy: ±${Math.round(coords.accuracyMeters)}m` : ''}
          {coords.capturedAt ? `\nCaptured: ${formatShortDate(coords.capturedAt)} UTC` : ''}
        </Text>
      )}
      {warning && <Text style={styles.warnText}>{warning}</Text>}
      {error && <Text style={styles.errText}>{error}</Text>}
    </View>
  );
}

export function PodPhotoPreviewCard({
  uri,
  sizeBytes,
  scanStatus,
  uploading,
  disabled,
  onCapture,
  onUpload,
  onClear,
}: {
  uri: string | null;
  sizeBytes: number;
  scanStatus: 'pending' | 'clean' | 'quarantined' | 'scan_failed' | null;
  uploading: boolean;
  disabled: boolean;
  onCapture: () => void;
  onUpload: () => void;
  onClear: () => void;
}) {
  return (
    <View style={styles.subCard}>
      <Text style={styles.subTitle}>1. Delivery Photograph</Text>
      {!uri ? (
        <TouchableOpacity style={styles.gpsBtn} disabled={disabled} onPress={onCapture}>
          <Text style={styles.btnText}>Open Camera &amp; Take Photo</Text>
        </TouchableOpacity>
      ) : (
        <>
          <Image source={{ uri }} style={styles.previewImage} resizeMode="cover" />
          <Text style={styles.mutedText}>
            Size: {(sizeBytes / 1024).toFixed(1)} KB · Scan: {scanStatus ?? 'not uploaded yet'}
          </Text>
          <View style={styles.rowGap}>
            <TouchableOpacity
              style={[styles.gpsBtn, styles.flex1]}
              disabled={disabled || uploading}
              onPress={onUpload}
            >
              <Text style={styles.btnText}>
                {uploading ? 'Uploading & Scanning...' : scanStatus === 'clean' ? 'Scanned Clean' : 'Upload & Scan'}
              </Text>
            </TouchableOpacity>
            <TouchableOpacity
              style={styles.secondaryBtn}
              disabled={uploading}
              onPress={onClear}
            >
              <Text style={styles.secondaryBtnText}>Retake</Text>
            </TouchableOpacity>
          </View>
        </>
      )}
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
  gpsBtn: {
    backgroundColor: deliveryTheme.primary,
    borderRadius: 8,
    paddingVertical: 10,
    alignItems: 'center',
  },
  previewImage: {
    width: '100%',
    height: 180,
    borderRadius: 10,
    borderWidth: 1,
    borderColor: deliveryTheme.border,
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
