import React, { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import {
  ActivityIndicator,
  RefreshControl,
  SafeAreaView,
  ScrollView,
  StyleSheet,
  Switch,
  Text,
  TextInput,
  TouchableOpacity,
  View,
} from 'react-native';
import { StatusBar } from 'expo-status-bar';
import * as ImagePicker from 'expo-image-picker';
import { deliveryTheme } from './src/theme';
import { deliverySupabase, isDeliverySupabaseConfigured } from './src/lib/supabase';
import { generateUuidV4, uploadDeliveryEvidence } from './src/lib/media';
import {
  fetchPartnerDashboardData,
  markAllNotificationsReadMobile,
  markNotificationRead,
  partnerSetAvailabilityRpc,
  submitDeliveryPodRpc,
  transitionAssignmentStatusRpc,
  transitionShipmentStatusRpc,
} from './src/lib/api';
import {
  captureDeviceGpsLocation,
  getDeviceConnectivity,
} from './src/lib/native';
import {
  buildOfflineActionItem,
  createOfflineQueueReplayCoordinator,
  offlineQueueStorage,
  partitionQueueForPartner,
} from './src/lib/offlineQueueStorage';
import {
  canSafelyRetryOfflineAction,
  canSubmitDropAndGoPod,
  canTogglePartnerAvailability,
  createAvailabilityToggleController,
  formatInr,
  formatShortDate,
  getNextAssignmentStatuses,
  getNextShipmentStatuses,
  getPartnerLockoutMessage,
  humanizeStatus,
  isAuthSessionExpiredError,
  isFreshGpsTimestamp,
  isNetworkErrorMessage,
  isPartnerActive,
  isValidTrackingNumber,
  normalizeTrackingNumber,
  validateExceptionReport,
  validateGpsCoordinates,
} from './src/lib/operations';
import {
  DeliveryTaskCard,
  EmptyState,
  ExceptionForm,
  LoadingState,
  LocationPermissionCard,
  OfflineStatusIndicator,
  PartnerLockoutBanner,
  PodPhotoPreviewCard,
  ShipmentCard,
} from './src/components/MobileParts';
import { BarcodeScannerModal } from './src/components/BarcodeScannerModal';
import type {
  AssignmentRow,
  DeliveryAuthorisationRow,
  DeliveryExceptionCategory,
  DeliveryTab,
  GpsCoordinates,
  HubOption,
  NotificationRow,
  OfflineActionItem,
  PartnerProfile,
  ShipmentRow,
  ShipmentStatus,
} from './src/types';

const TABS: Array<{ key: DeliveryTab; label: string }> = [
  { key: 'home', label: 'Home' },
  { key: 'pickups', label: 'Pickups' },
  { key: 'hubs', label: 'Hubs' },
  { key: 'pod', label: 'POD' },
  { key: 'history', label: 'History' },
  { key: 'profile', label: 'Profile' },
];

export default function App() {
  const [tab, setTab] = useState<DeliveryTab>('home');
  const [userId, setUserId] = useState<string | null>(null);
  const [authHydrated, setAuthHydrated] = useState(false);
  const [queueHydrated, setQueueHydrated] = useState(false);
  const [emailInput, setEmailInput] = useState('');
  const [passwordInput, setPasswordInput] = useState('');
  const [authError, setAuthError] = useState<string | null>(null);
  const [sessionExpired, setSessionExpired] = useState(false);

  const [isOnline, setIsOnline] = useState(true);
  const [loading, setLoading] = useState(false);
  const [refreshing, setRefreshing] = useState(false);
  const [dataError, setDataError] = useState<string | null>(null);
  const [actionMessage, setActionMessage] = useState<string | null>(null);

  const [profile, setProfile] = useState<PartnerProfile | null>(null);
  const [isAvailable, setIsAvailable] = useState(false);
  const [assignments, setAssignments] = useState<AssignmentRow[]>([]);
  const [shipments, setShipments] = useState<ShipmentRow[]>([]);
  const [hubs, setHubs] = useState<HubOption[]>([]);
  const [authorisations, setAuthorisations] = useState<DeliveryAuthorisationRow[]>([]);
  const [notifications, setNotifications] = useState<NotificationRow[]>([]);
  const [offlineQueue, setOfflineQueue] = useState<OfflineActionItem[]>([]);
  const [storedQueueAll, setStoredQueueAll] = useState<OfflineActionItem[]>([]);

  // Hub scan state
  const [scannerVisible, setScannerVisible] = useState(false);
  const [scanInput, setScanInput] = useState('');
  const [selectedHubId, setSelectedHubId] = useState<string>('');
  const [hubNote, setHubNote] = useState('');

  // Exception form state
  const [exceptionTargetShipmentId, setExceptionTargetShipmentId] = useState<string | null>(null);
  const [exceptionCategory, setExceptionCategory] = useState<DeliveryExceptionCategory | null>(null);
  const [exceptionNote, setExceptionNote] = useState('');

  // Drop-and-Go POD state
  const [podShipmentId, setPodShipmentId] = useState<string>('');
  const [podPhotoUri, setPodPhotoUri] = useState<string | null>(null);
  const [podPhotoMime, setPodPhotoMime] = useState<string>('image/jpeg');
  const [podPhotoSize, setPodPhotoSize] = useState<number>(0);
  const [podEvidenceId, setPodEvidenceId] = useState<string>('');
  const [podScanStatus, setPodScanStatus] = useState<'pending' | 'clean' | 'quarantined' | 'scan_failed' | null>(null);
  const [podGpsCoords, setPodGpsCoords] = useState<GpsCoordinates | null>(null);
  const [podGpsWarning, setPodGpsWarning] = useState<string | undefined>(undefined);
  const [podGpsError, setPodGpsError] = useState<string | undefined>(undefined);
  const [podNote, setPodNote] = useState('');
  const [podMessage, setPodMessage] = useState<string | null>(null);

  // Duplicate-action guard, availability controller & single-flight offline replay coordinator
  const inFlightRef = useRef<Set<string>>(new Set());
  const availabilityControllerRef = useRef(createAvailabilityToggleController());
  const replayCoordinatorRef = useRef(createOfflineQueueReplayCoordinator());
  const [busyKey, setBusyKey] = useState<string | null>(null);

  const activePartner = isPartnerActive(profile?.status);
  const lockoutMessage = profile ? getPartnerLockoutMessage(profile.status) : null;

  const shipmentById = useMemo(() => {
    const map = new Map<string, ShipmentRow>();
    for (const s of shipments) map.set(s.id, s);
    return map;
  }, [shipments]);

  const authByOrderId = useMemo(() => {
    const map = new Map<string, DeliveryAuthorisationRow>();
    for (const a of authorisations) map.set(a.order_id, a);
    return map;
  }, [authorisations]);

  const refreshConnectivity = useCallback(async () => {
    const state = await getDeviceConnectivity();
    setIsOnline(state.online);
    return state.online;
  }, []);

  const loadDashboard = useCallback(async (uid: string, isRefresh = false) => {
    if (isRefresh) setRefreshing(true);
    else setLoading(true);
    setDataError(null);
    const online = await refreshConnectivity();
    if (!online) {
      setDataError('Device is offline. Showing last loaded read-only data.');
      setLoading(false);
      setRefreshing(false);
      return;
    }
    const res = await fetchPartnerDashboardData(uid);
    if (res.error || !res.data) {
      const msg = res.error ?? 'Failed to load partner workspace.';
      if (isAuthSessionExpiredError(msg)) {
        setSessionExpired(true);
      }
      setDataError(msg);
    } else {
      setSessionExpired(false);
      setProfile(res.data.profile);
      setIsAvailable(Boolean(res.data.profile?.is_available));
      setAssignments(res.data.assignments);
      setShipments(res.data.shipments);
      setHubs(res.data.hubs);
      setAuthorisations(res.data.authorisations);
      setNotifications(res.data.notifications);
      if (!selectedHubId && res.data.hubs.length > 0) {
        setSelectedHubId(res.data.hubs[0].id);
      }
    }
    setLoading(false);
    setRefreshing(false);
  }, [selectedHubId, refreshConnectivity]);

  useEffect(() => {
    void refreshConnectivity();
    const timer = setInterval(() => {
      void refreshConnectivity();
    }, 15_000);
    return () => clearInterval(timer);
  }, [refreshConnectivity]);

  const persistQueueAll = useCallback(async (nextAll: OfflineActionItem[]) => {
    setStoredQueueAll(nextAll);
    const writeRes = await offlineQueueStorage.save(nextAll);
    if (!writeRes.ok) {
      setDataError(`Offline queue persistence error: ${writeRes.error ?? 'write failed'}`);
    }
    return writeRes.ok;
  }, []);

  // Step 1 & 2 startup sequence: restore SecureStore auth FIRST, then hydrate AsyncStorage queue.
  useEffect(() => {
    let active = true;
    async function hydrateStartup() {
      let restoredUserId: string | null = null;
      if (deliverySupabase) {
        try {
          const { data: sessionRes, error: sessionErr } = await deliverySupabase.auth.getSession();
          if (!sessionErr && sessionRes.session?.user) {
            const { data: userRes, error: userErr } = await deliverySupabase.auth.getUser();
            if (!userErr && userRes.user) {
              restoredUserId = userRes.user.id;
            } else if (isAuthSessionExpiredError(userErr?.message)) {
              // Session explicitly expired or revoked on server — clear persisted session safely.
              await deliverySupabase.auth.signOut();
              if (active) setSessionExpired(true);
            } else {
              // Offline / transient network failure during startup — preserve persisted session!
              restoredUserId = sessionRes.session.user.id;
              if (active) setDataError('Offline: restored saved session without server re-check.');
            }
          }
        } catch {
          if (active) setDataError('Unable to restore saved session. Sign in again.');
        }
      }
      if (!active) return;
      setUserId(restoredUserId);
      setAuthHydrated(true);

      const loaded = await offlineQueueStorage.load();
      if (!active) return;
      if (!loaded.ok) {
        setDataError(loaded.error ?? 'Offline queue storage could not be loaded.');
        setStoredQueueAll([]);
      } else {
        setStoredQueueAll(loaded.items);
        if (loaded.migrated || loaded.rejectedCount > 0) {
          await offlineQueueStorage.save(loaded.items);
        }
        if (loaded.rejectedCount > 0) {
          setActionMessage(
            `Skipped ${loaded.rejectedCount} invalid or duplicate queued offline record(s).`,
          );
        }
      }
      setQueueHydrated(true);

      if (restoredUserId) {
        void loadDashboard(restoredUserId);
      }
    }
    void hydrateStartup();

    if (!deliverySupabase) {
      return () => {
        active = false;
      };
    }
    const { data: sub } = deliverySupabase.auth.onAuthStateChange((event, session) => {
      if (event === 'SIGNED_OUT' || (!session && event === 'TOKEN_REFRESHED')) {
        setSessionExpired(event === 'TOKEN_REFRESHED');
        setUserId(null);
        setProfile(null);
        setAssignments([]);
        setShipments([]);
        setAuthorisations([]);
        setNotifications([]);
        setIsAvailable(false);
        setOfflineQueue([]);
      }
    });
    return () => {
      active = false;
      sub.subscription.unsubscribe();
    };
  }, [loadDashboard]);

  // Partition hydrated queue records strictly by authenticated (userId, partnerId).
  useEffect(() => {
    if (!authHydrated || !queueHydrated) return;
    if (!userId || !profile?.id) {
      setOfflineQueue([]);
      return;
    }
    const { owned } = partitionQueueForPartner(storedQueueAll, userId, profile.id);
    setOfflineQueue(owned);
  }, [authHydrated, queueHydrated, userId, profile?.id, storedQueueAll]);

  async function withActionLock(key: string, fn: () => Promise<void>) {
    if (inFlightRef.current.has(key)) return;
    inFlightRef.current.add(key);
    setBusyKey(key);
    try {
      await fn();
    } finally {
      inFlightRef.current.delete(key);
      setBusyKey(null);
    }
  }

  async function handleSignIn() {
    if (!deliverySupabase) {
      setAuthError('Supabase Cloud is not configured.');
      return;
    }
    setLoading(true);
    setAuthError(null);
    const { data, error } = await deliverySupabase.auth.signInWithPassword({
      email: emailInput.trim(),
      password: passwordInput,
    });
    if (error || !data.user) {
      setAuthError(error?.message ?? 'Sign-in failed.');
      setLoading(false);
      return;
    }
    const { data: roleRows, error: roleErr } = await deliverySupabase
      .from('user_roles')
      .select('role')
      .eq('user_id', data.user.id);
    const ok =
      !roleErr &&
      (roleRows ?? []).some((r) =>
        ['delivery_partner', 'super_admin', 'admin', 'ops_manager'].includes(String(r.role)),
      );
    if (!ok) {
      await deliverySupabase.auth.signOut();
      setAuthError('Account does not have delivery_partner access.');
      setLoading(false);
      return;
    }
    setSessionExpired(false);
    setUserId(data.user.id);
    await loadDashboard(data.user.id);
  }

  async function handleSignOut() {
    if (!deliverySupabase) return;
    const retainedCount = storedQueueAll.length;
    await deliverySupabase.auth.signOut();
    setUserId(null);
    setProfile(null);
    setAssignments([]);
    setShipments([]);
    setAuthorisations([]);
    setNotifications([]);
    setIsAvailable(false);
    // Clear in-memory view only; do NOT silently drop or replay owner-tagged persisted queue records.
    setOfflineQueue([]);
    setSessionExpired(false);
    setActionMessage(
      retainedCount > 0
        ? `Signed out. ${retainedCount} queued record(s) remain safely bound to their original owner and will not replay until that partner signs in.`
        : null,
    );
    setPodMessage(null);
    setPodPhotoUri(null);
    setPodEvidenceId('');
    setPodScanStatus(null);
    setPodGpsCoords(null);
  }

  async function handleToggleAvailability(nextValue: boolean) {
    if (!userId || !profile) return;
    const confirmed = Boolean(profile.is_available);
    await withActionLock('availability', async () => {
      setDataError(null);
      const outcome = await availabilityControllerRef.current.toggle({
        partnerStatus: profile.status,
        isOnline,
        lastConfirmed: confirmed,
        nextValue,
        updateRpc: partnerSetAvailabilityRpc,
      });
      // Server is authoritative: never leave optimistic value on error.
      setIsAvailable(outcome.isAvailable);
      if (outcome.sessionExpired) setSessionExpired(true);
      if (!outcome.updated) {
        if (outcome.error) setDataError(outcome.error);
        return;
      }
      setProfile((prev) => (prev ? { ...prev, is_available: outcome.isAvailable } : prev));
      setActionMessage(
        outcome.isAvailable ? 'You are now Online for assignments.' : 'You are now Offline.',
      );
    });
  }

  async function queueOfflineAssignmentAction(
    assignment: AssignmentRow,
    nextStatus: 'accepted' | 'picked_up' | 'in_transit' | 'failed',
  ) {
    if (!userId || !profile?.id) return;
    const candidate = buildOfflineActionItem({
      id: `${assignment.id}-${Date.now()}`,
      kind: 'assignment_status',
      targetId: assignment.id,
      expectedFromStatus: assignment.status,
      nextStatus,
      userId,
      partnerId: profile.id,
    });
    if (storedQueueAll.some((item) => item.idempotencyKey === candidate.idempotencyKey)) {
      setActionMessage('This offline update is already queued (duplicate prevented).');
      return;
    }
    const ok = await persistQueueAll([...storedQueueAll, candidate]);
    if (ok) {
      setActionMessage('Offline: saved assignment update locally for safe server-verified retry.');
    }
  }

  async function handleAssignmentTransition(
    assignment: AssignmentRow,
    nextStatus: 'accepted' | 'picked_up' | 'in_transit' | 'failed',
  ) {
    if (!authHydrated || !queueHydrated || !userId || !profile?.id || !activePartner) return;
    await withActionLock(`assign:${assignment.id}`, async () => {
      setDataError(null);
      setActionMessage(null);
      const online = await refreshConnectivity();
      if (!online) {
        await queueOfflineAssignmentAction(assignment, nextStatus);
        return;
      }
      const res = await transitionAssignmentStatusRpc(assignment.id, nextStatus);
      if (res.error) {
        if (isAuthSessionExpiredError(res.error)) {
          setSessionExpired(true);
          setDataError(res.error);
          return;
        }
        setDataError(res.error);
        if (isNetworkErrorMessage(res.error)) {
          await queueOfflineAssignmentAction(assignment, nextStatus);
        }
        return;
      }
      setActionMessage(`Assignment updated to ${humanizeStatus(nextStatus)}.`);
      await loadDashboard(userId, true);
    });
  }

  async function handleShipmentTransition(
    shipment: ShipmentRow,
    nextStatus: Exclude<ShipmentStatus, 'delivered'>,
    note?: string,
    hubId?: string,
  ) {
    if (!userId || !activePartner) return;
    await withActionLock(`ship:${shipment.id}`, async () => {
      setDataError(null);
      setActionMessage(null);
      const res = await transitionShipmentStatusRpc({
        shipmentId: shipment.id,
        nextStatus,
        note,
        hubId,
      });
      if (res.error) {
        if (isAuthSessionExpiredError(res.error)) setSessionExpired(true);
        setDataError(res.error);
        return;
      }
      setActionMessage(`${shipment.tracking_number} moved to ${humanizeStatus(nextStatus)}.`);
      setHubNote('');
      await loadDashboard(userId, true);
    });
  }

  async function handleSubmitException(shipment: ShipmentRow) {
    if (!userId || !activePartner) return;
    const validation = validateExceptionReport({
      category: exceptionCategory,
      note: exceptionNote,
    });
    if (!validation.valid || !validation.formattedNote) {
      setDataError(validation.error ?? 'Invalid exception report.');
      return;
    }
    await handleShipmentTransition(shipment, 'exception', validation.formattedNote);
    setExceptionTargetShipmentId(null);
    setExceptionCategory(null);
    setExceptionNote('');
  }

  async function handleSafeRetryOfflineQueue() {
    if (!authHydrated || !queueHydrated) {
      setDataError('Waiting for session and offline queue hydration before retry.');
      return;
    }
    if (!userId || !profile?.id || !activePartner || offlineQueue.length === 0) return;
    await withActionLock('offline-retry', async () => {
      const online = await refreshConnectivity();
      const result = await replayCoordinatorRef.current.run({
        authHydrated,
        queueHydrated,
        userId,
        partnerId: profile.id,
        isOnline: online,
        storedItems: storedQueueAll,
        fetchAuthoritativeState: async () => {
          const fresh = await fetchPartnerDashboardData(userId);
          if (fresh.error || !fresh.data) {
            return {
              error: fresh.error ?? 'Could not fetch authoritative server state.',
              assignments: [],
              shipments: [],
            };
          }
          return {
            error: null,
            partnerId: fresh.data.profile?.id ?? null,
            partnerStatus: fresh.data.profile?.status ?? null,
            assignments: fresh.data.assignments,
            shipments: fresh.data.shipments,
          };
        },
        executeAssignmentTransition: (item) =>
          transitionAssignmentStatusRpc(
            item.targetId,
            item.nextStatus as 'accepted' | 'picked_up' | 'in_transit' | 'failed',
            item.note,
          ),
      });

      if (result.sessionExpired) setSessionExpired(true);
      if (result.skipped) {
        setDataError(result.skipReason ?? 'Offline replay skipped.');
        return;
      }
      if (result.messages.length > 0) {
        setActionMessage(result.messages[result.messages.length - 1]);
      } else if (result.replayedCount > 0) {
        setActionMessage(`Safely replayed ${result.replayedCount} queued assignment update(s).`);
      }
      await persistQueueAll(result.nextStoredItems);
      await loadDashboard(userId, true);
    });
  }

  async function handleCapturePodPhoto() {
    if (!activePartner) {
      setPodMessage('Only active, approved partners may capture delivery evidence.');
      return;
    }
    const perm = await ImagePicker.requestCameraPermissionsAsync();
    if (!perm.granted) {
      setPodMessage('Camera permission is required to capture Drop-and-Go Proof of Delivery.');
      return;
    }
    const result = await ImagePicker.launchCameraAsync({
      mediaTypes: ['images'],
      quality: 0.7,
    });
    if (result.canceled || !result.assets[0]) return;
    const asset = result.assets[0];
    setPodPhotoUri(asset.uri);
    setPodPhotoMime(asset.mimeType || 'image/jpeg');
    setPodPhotoSize(asset.fileSize || 0);
    setPodEvidenceId('');
    setPodScanStatus(null);
    setPodMessage('Photo captured. Review preview, then tap "Upload & Scan".');
  }

  async function handleUploadPodPhoto(shipment: ShipmentRow) {
    if (!userId || !activePartner || !podPhotoUri) return;
    if (podPhotoSize <= 0) {
      setPodMessage('Unable to verify photo byte size. Retake the photo.');
      return;
    }
    let evidenceId: string;
    try {
      evidenceId = generateUuidV4();
    } catch (err) {
      setPodMessage((err as Error).message);
      return;
    }
    await withActionLock('pod-upload', async () => {
      setPodMessage('Uploading to private storage and running malware scan...');
      const linkedAssignment = assignments.find((a) => a.shipment_id === shipment.id);
      const up = await uploadDeliveryEvidence({
        orderId: shipment.order_id,
        shipmentId: shipment.id,
        assignmentId: linkedAssignment?.id,
        uploadedBy: userId,
        stage: 'delivery_pod',
        evidenceId,
        uri: podPhotoUri,
        mimeType: podPhotoMime,
        sizeBytes: podPhotoSize,
        notes: podNote.trim() || undefined,
      });
      setPodMessage(up.message);
      if (up.evidenceId) setPodEvidenceId(up.evidenceId);
      setPodScanStatus(up.scanStatus ?? 'scan_failed');
    });
  }

  async function handleCaptureGps() {
    await withActionLock('pod-gps', async () => {
      setPodGpsError(undefined);
      setPodGpsWarning(undefined);
      const res = await captureDeviceGpsLocation();
      if (!res.ok || !res.coords) {
        setPodGpsCoords(null);
        setPodGpsError(res.error ?? 'Failed to capture GPS position.');
        return;
      }
      setPodGpsCoords(res.coords);
      setPodGpsWarning(res.warning);
    });
  }

  async function handleSubmitPod(shipment: ShipmentRow) {
    if (!userId) return;
    if (!isFreshGpsTimestamp(podGpsCoords?.capturedAt)) {
      setPodMessage('GPS reading is stale or missing. Tap "Re-capture Fresh GPS" before submitting POD.');
      return;
    }
    const auth = authByOrderId.get(shipment.order_id);
    const gpsValidation = podGpsCoords
      ? validateGpsCoordinates(
          podGpsCoords.latitude,
          podGpsCoords.longitude,
          podGpsCoords.accuracyMeters,
        )
      : { valid: false, error: 'Capture fresh device GPS first.' };
    const readiness = canSubmitDropAndGoPod({
      partnerStatus: profile?.status,
      shipmentStatus: shipment.status,
      hasAuthorisation: auth?.status === 'authorised',
      evidenceId: podEvidenceId,
      scanStatus: podScanStatus,
      gpsValidation,
      isSubmitting: busyKey === 'pod-submit',
    });
    if (!readiness.ready || !gpsValidation.coords) {
      setPodMessage(readiness.reason ?? 'POD requirements not satisfied.');
      return;
    }
    await withActionLock('pod-submit', async () => {
      const res = await submitDeliveryPodRpc({
        shipmentId: shipment.id,
        evidenceId: podEvidenceId,
        gpsLatitude: gpsValidation.coords!.latitude,
        gpsLongitude: gpsValidation.coords!.longitude,
        deliveryNote: podNote,
      });
      if (res.error || !res.data) {
        if (isAuthSessionExpiredError(res.error)) setSessionExpired(true);
        setPodMessage(res.error ?? 'POD submission failed.');
        return;
      }
      setPodMessage(`Drop-and-Go POD confirmed by server (record ${res.data.pod_record_id.slice(0, 8)}).`);
      setPodPhotoUri(null);
      setPodPhotoSize(0);
      setPodEvidenceId('');
      setPodScanStatus(null);
      setPodGpsCoords(null);
      setPodGpsWarning(undefined);
      setPodNote('');
      await loadDashboard(userId, true);
    });
  }

  const normalizedScan = normalizeTrackingNumber(scanInput);
  const scannedShipment = normalizedScan
    ? shipments.find((s) => normalizeTrackingNumber(s.tracking_number) === normalizedScan)
    : undefined;
  const scannedAssignment = scannedShipment
    ? assignments.find((a) => a.shipment_id === scannedShipment.id)
    : undefined;

  const activePodShipment =
    shipments.find((s) => s.id === podShipmentId) ??
    shipments.find((s) => s.status === 'out_for_delivery');
  const activePodAuth = activePodShipment ? authByOrderId.get(activePodShipment.order_id) : undefined;

  const activeAssignments = assignments.filter(
    (a) => !['completed', 'failed', 'cancelled'].includes(a.status),
  );
  const pickups = activeAssignments.filter((a) => a.assignment_type === 'pickup');
  const historyAssignments = assignments.filter((a) =>
    ['completed', 'failed', 'cancelled'].includes(a.status),
  );
  const completedPayout = assignments
    .filter((a) => a.status === 'completed')
    .reduce((sum, a) => sum + Number(a.partner_payout_inr ?? 0), 0);
  const unreadNotifications = notifications.filter((n) => !n.read_at).length;
  const availabilityGate = canTogglePartnerAvailability({
    partnerStatus: profile?.status,
    isOnline,
    isUpdating: busyKey === 'availability',
    currentValue: isAvailable,
  });

  return (
    <SafeAreaView style={styles.root}>
      <StatusBar style="light" />
      <BarcodeScannerModal
        visible={scannerVisible}
        onClose={() => setScannerVisible(false)}
        onTrackingScanned={(trk) => {
          setScannerVisible(false);
          setScanInput(trk);
          setActionMessage(`Scanned ${trk} — verify shipment details before confirming transition.`);
        }}
      />
      <View style={styles.header}>
        <View style={styles.brandRow}>
          <View style={styles.logo}>
            <Text style={styles.logoText}>P</Text>
          </View>
          <View>
            <Text style={styles.title}>PLAZ Delivery</Text>
            <Text style={styles.subtitle}>
              {profile ? `${profile.partner_code} · ${humanizeStatus(profile.status)}` : 'Partner Mobile'}
            </Text>
          </View>
        </View>
        <View
          style={[
            styles.availabilityRow,
            !availabilityGate.allowed && styles.availabilityDisabled,
          ]}
        >
          {busyKey === 'availability' && (
            <ActivityIndicator size="small" color={deliveryTheme.sky} />
          )}
          <Text style={styles.availLabel}>{availabilityGate.label}</Text>
          <Switch
            value={isAvailable}
            disabled={!availabilityGate.allowed}
            onValueChange={(v: boolean) => void handleToggleAvailability(v)}
          />
        </View>
      </View>

      <ScrollView
        contentContainerStyle={styles.content}
        refreshControl={
          <RefreshControl
            refreshing={refreshing}
            onRefresh={() => {
              if (userId) void loadDashboard(userId, true);
            }}
            tintColor={deliveryTheme.primary}
          />
        }
      >
        {!isDeliverySupabaseConfigured && (
          <View style={styles.warningCard}>
            <Text style={styles.warningTitle}>Supabase Cloud Not Linked</Text>
            <Text style={styles.bodyText}>
              Set EXPO_PUBLIC_SUPABASE_URL and EXPO_PUBLIC_SUPABASE_ANON_KEY to connect to PLAZ.
            </Text>
          </View>
        )}

        {lockoutMessage && <PartnerLockoutBanner message={lockoutMessage} />}
        <OfflineStatusIndicator
          online={isOnline}
          sessionExpired={sessionExpired}
          queuedCount={offlineQueue.length}
          lastError={dataError}
          onRetry={() => void handleSafeRetryOfflineQueue()}
          onReSignIn={() => void handleSignOut()}
        />

        {!authHydrated && isDeliverySupabaseConfigured && (
          <LoadingState label="Restoring saved session..." />
        )}

        {authHydrated && isDeliverySupabaseConfigured && !userId && (
          <View style={styles.card}>
            <Text style={styles.cardTitle}>Delivery Partner Sign In</Text>
            <TextInput
              style={styles.input}
              autoCapitalize="none"
              keyboardType="email-address"
              placeholder="Partner email"
              placeholderTextColor={deliveryTheme.muted}
              value={emailInput}
              onChangeText={setEmailInput}
            />
            <TextInput
              style={styles.input}
              secureTextEntry
              placeholder="Password"
              placeholderTextColor={deliveryTheme.muted}
              value={passwordInput}
              onChangeText={setPasswordInput}
            />
            <TouchableOpacity style={styles.button} onPress={() => void handleSignIn()} disabled={loading}>
              <Text style={styles.buttonText}>{loading ? 'Signing in...' : 'Sign In'}</Text>
            </TouchableOpacity>
            {authError && <Text style={styles.errorText}>{authError}</Text>}
          </View>
        )}

        {loading && <LoadingState label="Syncing assigned shipments..." />}
        {dataError && <Text style={styles.errorText}>{dataError}</Text>}
        {actionMessage && <Text style={styles.infoText}>{actionMessage}</Text>}

        {tab === 'home' && userId && (
          <View style={styles.card}>
            <Text style={styles.cardTitle}>Today&apos;s Operations</Text>
            <View style={styles.kpiRow}>
              <View style={styles.kpiBox}>
                <Text style={styles.kpiValue}>{activeAssignments.length}</Text>
                <Text style={styles.kpiLabel}>Active</Text>
              </View>
              <View style={styles.kpiBox}>
                <Text style={styles.kpiValue}>{pickups.length}</Text>
                <Text style={styles.kpiLabel}>Pickups</Text>
              </View>
              <View style={styles.kpiBox}>
                <Text style={styles.kpiValue}>{unreadNotifications}</Text>
                <Text style={styles.kpiLabel}>Alerts</Text>
              </View>
            </View>
            <Text style={styles.bodyText}>
              Network: {isOnline ? 'Connected' : 'Offline'} · Recorded payouts: {formatInr(completedPayout)}
            </Text>
            <View style={styles.sectionGap}>
              <View style={{ flexDirection: 'row', alignItems: 'center', justifyContent: 'space-between' }}>
                <Text style={styles.subHeading}>
                  Notification Centre ({unreadNotifications} unread)
                </Text>
                {unreadNotifications > 0 && (
                  <TouchableOpacity
                    style={styles.outlineBtnSmall}
                    onPress={() => {
                      void markAllNotificationsReadMobile(userId).then((r) => {
                        if (r.error) setDataError(r.error);
                        else {
                          setActionMessage('All notifications marked read.');
                          void loadDashboard(userId, true);
                        }
                      });
                    }}
                  >
                    <Text style={styles.outlineBtnText}>Mark all read</Text>
                  </TouchableOpacity>
                )}
              </View>
              {notifications.length === 0 ? (
                <Text style={styles.metaText}>No notifications yet. Pull down to refresh.</Text>
              ) : (
                notifications.slice(0, 20).map((n) => {
                  const text = `${n.title} ${n.body}`.toLowerCase();
                  const targetTab: DeliveryTab | null = /kyc|account|status|suspended|approved|rejected/.test(text)
                    ? 'profile'
                    : /pod|out for delivery|delivered/.test(text)
                      ? 'pod'
                      : /hub|transfer|scan/.test(text)
                        ? 'hubs'
                        : /assignment|pickup|shipment|exception/.test(text)
                          ? 'pickups'
                          : null;
                  return (
                    <TouchableOpacity
                      key={n.id}
                      style={[styles.notifCard, !n.read_at && styles.notifUnread]}
                      onPress={() => {
                        if (!n.read_at) {
                          void markNotificationRead(n.id).then(() => {
                            if (userId) void loadDashboard(userId, true);
                          });
                        }
                        if (targetTab) setTab(targetTab);
                      }}
                    >
                      <Text style={styles.notifTitle}>
                        {n.read_at ? '' : '● '}{n.title}
                      </Text>
                      <Text style={styles.bodyText}>{n.body}</Text>
                      <Text style={styles.metaText}>
                        {formatShortDate(n.created_at)}{targetTab ? ` · Tap to open ${humanizeStatus(targetTab)}` : ''}
                      </Text>
                    </TouchableOpacity>
                  );
                })
              )}
            </View>
          </View>
        )}

        {tab === 'pickups' && userId && (
          <View style={styles.card}>
            <Text style={styles.cardTitle}>Assigned Tasks &amp; Pickups</Text>
            {activeAssignments.length === 0 ? (
              <EmptyState
                title="No active assignments"
                subtitle="Pull down to refresh once operations assigns a shipment."
              />
            ) : (
              activeAssignments.map((a) => {
                const ship = shipmentById.get(a.shipment_id);
                const nextOptions = getNextAssignmentStatuses(a.status);
                const isExceptionOpen = ship && exceptionTargetShipmentId === ship.id;
                return (
                  <DeliveryTaskCard key={a.id} assignment={a} shipment={ship}>
                    {activePartner && (
                      <View style={styles.actionWrap}>
                        {nextOptions.map((st) => (
                          <TouchableOpacity
                            key={st}
                            style={st === 'failed' ? styles.dangerBtnSmall : styles.smallActionBtn}
                            disabled={busyKey === `assign:${a.id}`}
                            onPress={() => void handleAssignmentTransition(a, st)}
                          >
                            <Text style={styles.smallActionText}>{humanizeStatus(st)}</Text>
                          </TouchableOpacity>
                        ))}
                        {ship && !['delivered', 'returned'].includes(ship.status) && (
                          <TouchableOpacity
                            style={styles.outlineBtnSmall}
                            onPress={() => setExceptionTargetShipmentId(ship.id)}
                          >
                            <Text style={styles.outlineBtnText}>Report Exception</Text>
                          </TouchableOpacity>
                        )}
                      </View>
                    )}
                    {isExceptionOpen && ship && (
                      <ExceptionForm
                        category={exceptionCategory}
                        note={exceptionNote}
                        submitting={busyKey === `ship:${ship.id}`}
                        onCategoryChange={setExceptionCategory}
                        onNoteChange={setExceptionNote}
                        onSubmit={() => void handleSubmitException(ship)}
                        onCancel={() => {
                          setExceptionTargetShipmentId(null);
                          setExceptionCategory(null);
                          setExceptionNote('');
                        }}
                      />
                    )}
                  </DeliveryTaskCard>
                );
              })
            )}
          </View>
        )}

        {tab === 'hubs' && userId && (
          <View style={styles.card}>
            <Text style={styles.cardTitle}>Hub Transfer &amp; Native Scan Intake</Text>
            <TouchableOpacity
              style={styles.button}
              onPress={() => setScannerVisible(true)}
            >
              <Text style={styles.buttonText}>Scan QR / Barcode with Camera</Text>
            </TouchableOpacity>
            <Text style={styles.metaText}>Manual fallback entry:</Text>
            <TextInput
              style={styles.input}
              autoCapitalize="characters"
              placeholder="e.g. TRK-20261224-ABCD"
              placeholderTextColor={deliveryTheme.muted}
              value={scanInput}
              onChangeText={setScanInput}
            />
            {scanInput.trim().length > 0 && !isValidTrackingNumber(scanInput) && (
              <Text style={styles.errorText}>Tracking number format must match TRK-XXXX.</Text>
            )}
            {normalizedScan && isValidTrackingNumber(scanInput) && !scannedShipment && (
              <Text style={styles.errorText}>
                Shipment not found in your authorised assignments.
              </Text>
            )}
            {hubs.length > 0 && (
              <View style={styles.chipRow}>
                {hubs.map((h) => (
                  <TouchableOpacity
                    key={h.id}
                    style={[styles.chip, selectedHubId === h.id && styles.chipActive]}
                    onPress={() => setSelectedHubId(h.id)}
                  >
                    <Text style={[styles.chipText, selectedHubId === h.id && styles.chipTextActive]}>
                      {h.code}
                    </Text>
                  </TouchableOpacity>
                ))}
              </View>
            )}
            <TextInput
              style={styles.input}
              placeholder="Optional custody note (min 5 chars for exception/returned)"
              placeholderTextColor={deliveryTheme.muted}
              value={hubNote}
              onChangeText={setHubNote}
            />
            {scannedShipment && (
              <ShipmentCard shipment={scannedShipment}>
                {scannedAssignment && (
                  <Text style={styles.metaText}>
                    Assignment: {humanizeStatus(scannedAssignment.assignment_type)} ·{' '}
                    {humanizeStatus(scannedAssignment.status)}
                  </Text>
                )}
                {activePartner && (
                  <View style={styles.actionWrap}>
                    {getNextShipmentStatuses(scannedShipment.status).map((ns) => (
                      <TouchableOpacity
                        key={ns}
                        style={ns === 'exception' || ns === 'returned' ? styles.dangerBtnSmall : styles.smallActionBtn}
                        disabled={busyKey === `ship:${scannedShipment.id}` || !isOnline}
                        onPress={() =>
                          void handleShipmentTransition(
                            scannedShipment,
                            ns as Exclude<ShipmentStatus, 'delivered'>,
                            hubNote,
                            selectedHubId || undefined,
                          )
                        }
                      >
                        <Text style={styles.smallActionText}>{humanizeStatus(ns)}</Text>
                      </TouchableOpacity>
                    ))}
                  </View>
                )}
              </ShipmentCard>
            )}
          </View>
        )}

        {tab === 'pod' && userId && (
          <View style={styles.card}>
            <Text style={styles.cardTitle}>Drop-and-Go Proof of Delivery</Text>
            <Text style={styles.bodyText}>
              Morning slot rule: leave parcel at customer&apos;s authorised drop location, upload a
              clean-scanned photo, capture fresh device GPS, and confirm via submit_delivery_pod().
            </Text>
            {!activePodShipment ? (
              <EmptyState
                title="No out_for_delivery shipment"
                subtitle="Only shipments in out_for_delivery status are eligible for POD submission."
              />
            ) : (
              <>
                <ShipmentCard shipment={activePodShipment}>
                  <Text style={styles.metaText}>
                    Authorisation:{' '}
                    {activePodAuth?.status === 'authorised'
                      ? `Authorised — "${activePodAuth.drop_location}"`
                      : 'MISSING OR REVOKED (POD blocked)'}
                  </Text>
                  {activePodAuth?.drop_instructions && (
                    <Text style={styles.metaText}>Instructions: {activePodAuth.drop_instructions}</Text>
                  )}
                </ShipmentCard>
                <PodPhotoPreviewCard
                  uri={podPhotoUri}
                  sizeBytes={podPhotoSize}
                  scanStatus={podScanStatus}
                  uploading={busyKey === 'pod-upload'}
                  disabled={!activePartner || !isOnline}
                  onCapture={() => void handleCapturePodPhoto()}
                  onUpload={() => void handleUploadPodPhoto(activePodShipment)}
                  onClear={() => {
                    setPodPhotoUri(null);
                    setPodPhotoSize(0);
                    setPodEvidenceId('');
                    setPodScanStatus(null);
                  }}
                />
                <LocationPermissionCard
                  coords={podGpsCoords}
                  capturing={busyKey === 'pod-gps'}
                  warning={podGpsWarning}
                  error={podGpsError}
                  onCapture={() => void handleCaptureGps()}
                />
                <TextInput
                  style={styles.input}
                  placeholder="Optional delivery note"
                  placeholderTextColor={deliveryTheme.muted}
                  value={podNote}
                  onChangeText={setPodNote}
                />
                <TouchableOpacity
                  style={styles.successBtn}
                  disabled={!activePartner || busyKey === 'pod-submit' || !isOnline}
                  onPress={() => void handleSubmitPod(activePodShipment)}
                >
                  <Text style={styles.buttonText}>
                    {busyKey === 'pod-submit' ? 'Submitting POD...' : 'Submit Drop-and-Go POD'}
                  </Text>
                </TouchableOpacity>
              </>
            )}
            {shipments.filter((s) => s.status === 'out_for_delivery').length > 1 && (
              <View style={styles.chipRow}>
                {shipments
                  .filter((s) => s.status === 'out_for_delivery')
                  .map((s) => (
                    <TouchableOpacity
                      key={s.id}
                      style={[styles.chip, activePodShipment?.id === s.id && styles.chipActive]}
                      onPress={() => {
                        setPodShipmentId(s.id);
                        setPodGpsCoords(null);
                        setPodGpsWarning(undefined);
                        setPodGpsError(undefined);
                        setPodPhotoUri(null);
                        setPodEvidenceId('');
                        setPodScanStatus(null);
                      }}
                    >
                      <Text style={styles.chipText}>{s.tracking_number}</Text>
                    </TouchableOpacity>
                  ))}
              </View>
            )}
            {podMessage && <Text style={styles.infoText}>{podMessage}</Text>}
          </View>
        )}

        {tab === 'history' && userId && (
          <View style={styles.card}>
            <Text style={styles.cardTitle}>Delivery History &amp; Recorded Payouts</Text>
            <Text style={styles.bodyText}>
              Completed payouts (read-only): {formatInr(completedPayout)}
            </Text>
            {historyAssignments.length === 0 ? (
              <EmptyState
                title="No completed history yet"
                subtitle="Delivered, failed, and cancelled assignments will appear here."
              />
            ) : (
              historyAssignments.map((a) => (
                <DeliveryTaskCard
                  key={a.id}
                  assignment={a}
                  shipment={shipmentById.get(a.shipment_id)}
                />
              ))
            )}
          </View>
        )}

        {tab === 'profile' && (
          <View style={styles.card}>
            <Text style={styles.cardTitle}>Partner Profile &amp; Vehicle Compliance</Text>
            {profile ? (
              <Text style={styles.bodyText}>
                Code: {profile.partner_code}
                {'\n'}Vehicle: {profile.vehicle_type} · Cold Box: {profile.has_cold_box ? 'Yes' : 'No'}
                {'\n'}Account Status: {humanizeStatus(profile.status)}
                {'\n'}Availability: {profile.is_available ? 'Online' : 'Offline'}
                {profile.review_note ? `\nReview Note: ${profile.review_note}` : ''}
              </Text>
            ) : (
              <Text style={styles.bodyText}>
                Sign in with an approved delivery_partner account to load profile details.
              </Text>
            )}
            {userId && (
              <TouchableOpacity style={styles.button} onPress={() => void handleSignOut()}>
                <Text style={styles.buttonText}>Sign Out</Text>
              </TouchableOpacity>
            )}
          </View>
        )}
      </ScrollView>

      <View style={styles.tabBar}>
        {TABS.map((item) => (
          <TouchableOpacity
            key={item.key}
            style={[styles.tabBtn, tab === item.key && styles.tabBtnActive]}
            onPress={() => setTab(item.key)}
          >
            <Text style={[styles.tabText, tab === item.key && styles.tabTextActive]}>
              {item.label}
            </Text>
          </TouchableOpacity>
        ))}
      </View>
    </SafeAreaView>
  );
}

const styles = StyleSheet.create({
  root: { flex: 1, backgroundColor: deliveryTheme.bg },
  header: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
    padding: 16,
    backgroundColor: deliveryTheme.surface,
    borderBottomWidth: 1,
    borderBottomColor: deliveryTheme.border,
  },
  brandRow: { flexDirection: 'row', alignItems: 'center', gap: 10 },
  logo: {
    width: 36,
    height: 36,
    borderRadius: 10,
    backgroundColor: deliveryTheme.primary,
    alignItems: 'center',
    justifyContent: 'center',
  },
  logoText: { color: '#fff', fontWeight: '700', fontSize: 16 },
  title: { color: deliveryTheme.text, fontWeight: '700', fontSize: 16 },
  subtitle: { color: deliveryTheme.sky, fontSize: 11 },
  availabilityRow: { flexDirection: 'row', alignItems: 'center', gap: 6 },
  availabilityDisabled: { opacity: 0.55 },
  availLabel: { color: deliveryTheme.text, fontSize: 12 },
  content: { padding: 16, gap: 14 },
  warningCard: {
    backgroundColor: 'rgba(245,158,11,0.12)',
    borderWidth: 1,
    borderColor: 'rgba(245,158,11,0.4)',
    borderRadius: 12,
    padding: 14,
  },
  warningTitle: { color: '#FDE68A', fontWeight: '700', fontSize: 13, marginBottom: 4 },
  card: {
    backgroundColor: deliveryTheme.surface,
    borderWidth: 1,
    borderColor: deliveryTheme.border,
    borderRadius: 14,
    padding: 16,
    gap: 10,
  },
  cardTitle: { color: deliveryTheme.text, fontSize: 15, fontWeight: '700' },
  subHeading: { color: deliveryTheme.text, fontSize: 13, fontWeight: '700' },
  bodyText: { color: deliveryTheme.muted, fontSize: 13, lineHeight: 19 },
  metaText: { color: deliveryTheme.sky, fontSize: 11 },
  kpiRow: { flexDirection: 'row', gap: 8 },
  kpiBox: {
    flex: 1,
    backgroundColor: deliveryTheme.bg,
    borderWidth: 1,
    borderColor: deliveryTheme.border,
    borderRadius: 10,
    padding: 10,
    alignItems: 'center',
  },
  kpiValue: { color: deliveryTheme.text, fontSize: 18, fontWeight: '700' },
  kpiLabel: { color: deliveryTheme.muted, fontSize: 11 },
  sectionGap: { gap: 8 },
  notifCard: {
    backgroundColor: deliveryTheme.bg,
    borderWidth: 1,
    borderColor: deliveryTheme.border,
    borderRadius: 10,
    padding: 10,
    gap: 3,
  },
  notifUnread: { borderColor: deliveryTheme.primary },
  notifTitle: { color: deliveryTheme.text, fontSize: 12, fontWeight: '700' },
  input: {
    borderWidth: 1,
    borderColor: deliveryTheme.border,
    backgroundColor: deliveryTheme.bg,
    color: deliveryTheme.text,
    borderRadius: 10,
    paddingHorizontal: 12,
    paddingVertical: 10,
  },
  button: {
    backgroundColor: deliveryTheme.primary,
    borderRadius: 10,
    paddingVertical: 12,
    alignItems: 'center',
  },
  successBtn: {
    backgroundColor: '#059669',
    borderRadius: 10,
    paddingVertical: 12,
    alignItems: 'center',
  },
  buttonText: { color: '#fff', fontWeight: '700', fontSize: 13 },
  actionWrap: { flexDirection: 'row', flexWrap: 'wrap', gap: 6, marginTop: 4 },
  smallActionBtn: {
    backgroundColor: deliveryTheme.primary,
    borderRadius: 8,
    paddingHorizontal: 10,
    paddingVertical: 6,
  },
  smallActionText: { color: '#fff', fontSize: 11, fontWeight: '700' },
  dangerBtnSmall: {
    backgroundColor: '#BE123C',
    borderRadius: 8,
    paddingHorizontal: 10,
    paddingVertical: 6,
  },
  outlineBtnSmall: {
    borderWidth: 1,
    borderColor: deliveryTheme.border,
    borderRadius: 8,
    paddingHorizontal: 10,
    paddingVertical: 6,
  },
  outlineBtnText: { color: deliveryTheme.text, fontSize: 11, fontWeight: '600' },
  chipRow: { flexDirection: 'row', flexWrap: 'wrap', gap: 6 },
  chip: {
    borderWidth: 1,
    borderColor: deliveryTheme.border,
    borderRadius: 999,
    paddingHorizontal: 10,
    paddingVertical: 5,
    backgroundColor: deliveryTheme.bg,
  },
  chipActive: {
    borderColor: deliveryTheme.primary,
    backgroundColor: 'rgba(37,99,235,0.28)',
  },
  chipText: { color: deliveryTheme.muted, fontSize: 11, fontWeight: '600' },
  chipTextActive: { color: '#fff' },
  infoText: { color: deliveryTheme.sky, fontSize: 12 },
  errorText: { color: '#FDA4AF', fontSize: 12 },
  tabBar: {
    flexDirection: 'row',
    borderTopWidth: 1,
    borderTopColor: deliveryTheme.border,
    backgroundColor: deliveryTheme.surface,
    paddingVertical: 8,
    paddingHorizontal: 6,
  },
  tabBtn: { flex: 1, alignItems: 'center', paddingVertical: 6, borderRadius: 8 },
  tabBtnActive: { backgroundColor: 'rgba(37,99,235,0.28)' },
  tabText: { color: deliveryTheme.muted, fontSize: 10, fontWeight: '600' },
  tabTextActive: { color: '#fff' },
});
