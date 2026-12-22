import React, { useCallback, useEffect, useState } from 'react';
import {
  ActivityIndicator,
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
import { deliveryTheme } from './src/theme';
import { deliverySupabase, isDeliverySupabaseConfigured } from './src/lib/supabase';
import { generateUuidV4, uploadDeliveryEvidence } from './src/lib/media';
import type { DeliveryTab } from './src/types';
import * as ImagePicker from 'expo-image-picker';

interface AssignmentRow {
  id: string;
  shipment_id: string;
  assignment_type: string;
  status: string;
  partner_payout_inr: number;
  delivery_otp_verified: boolean;
}

interface PartnerProfile {
  id: string;
  partner_code: string;
  vehicle_type: string;
  has_cold_box: boolean;
  status: string;
  is_available: boolean;
}

const TABS: Array<{ key: DeliveryTab; label: string }> = [
  { key: 'home', label: 'Home' },
  { key: 'pickups', label: 'Pickups' },
  { key: 'hubs', label: 'Hub Intake' },
  { key: 'deliveries', label: 'POD' },
  { key: 'earnings', label: 'Earnings' },
  { key: 'profile', label: 'Profile' },
];

export default function App() {
  const [tab, setTab] = useState<DeliveryTab>('home');
  const [isAvailable, setIsAvailable] = useState(false);
  const [otpInput, setOtpInput] = useState('');
  const [podMessage, setPodMessage] = useState<string | null>(null);
  const [orderIdInput, setOrderIdInput] = useState('');

  const [emailInput, setEmailInput] = useState('');
  const [passwordInput, setPasswordInput] = useState('');
  const [userId, setUserId] = useState<string | null>(null);
  const [loading, setLoading] = useState(false);
  const [authError, setAuthError] = useState<string | null>(null);
  const [dataError, setDataError] = useState<string | null>(null);
  const [assignments, setAssignments] = useState<AssignmentRow[]>([]);
  const [profile, setProfile] = useState<PartnerProfile | null>(null);

  const loadLivePartnerData = useCallback(async () => {
    if (!deliverySupabase) return;
    setLoading(true);
    setDataError(null);
    const [aRes, pRes] = await Promise.all([
      deliverySupabase
        .from('delivery_assignments')
        .select('id,shipment_id,assignment_type,status,partner_payout_inr,delivery_otp_verified')
        .order('created_at', { ascending: false })
        .limit(50),
      deliverySupabase
        .from('delivery_partners')
        .select('id,partner_code,vehicle_type,has_cold_box,status,is_available')
        .maybeSingle(),
    ]);
    if (aRes.error) setDataError(aRes.error.message);
    else setAssignments((aRes.data ?? []) as AssignmentRow[]);
    if (pRes.error) setDataError((prev) => prev ?? pRes.error.message);
    else if (pRes.data) {
      const p = pRes.data as PartnerProfile;
      setProfile(p);
      setIsAvailable(Boolean(p.is_available));
    }
    setLoading(false);
  }, []);

  useEffect(() => {
    if (!deliverySupabase) return;
    void deliverySupabase.auth.getUser().then(({ data }) => {
      if (data.user) {
        setUserId(data.user.id);
        void loadLivePartnerData();
      }
    });
  }, [loadLivePartnerData]);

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
    const ok = !roleErr && (roleRows ?? []).some((r) =>
      ['delivery_partner', 'super_admin', 'admin', 'ops_manager'].includes(String(r.role)),
    );
    if (!ok) {
      await deliverySupabase.auth.signOut();
      setAuthError('Account does not have delivery_partner access.');
      setLoading(false);
      return;
    }
    setUserId(data.user.id);
    await loadLivePartnerData();
  }

  async function handleSignOut() {
    if (!deliverySupabase) return;
    await deliverySupabase.auth.signOut();
    setUserId(null);
    setProfile(null);
    setAssignments([]);
    setIsAvailable(false);
  }

  async function handleToggleAvailability(nextValue: boolean) {
    setIsAvailable(nextValue);
    if (!deliverySupabase || !profile) return;
    const { error } = await deliverySupabase
      .from('delivery_partners')
      .update({ is_available: nextValue })
      .eq('id', profile.id);
    if (error) {
      setIsAvailable(!nextValue);
      setDataError(error.message);
    }
  }

  async function captureAndUploadPod() {
    const perm = await ImagePicker.requestCameraPermissionsAsync();
    if (!perm.granted) {
      setPodMessage('Camera permission is required to capture Proof of Delivery.');
      return;
    }
    const result = await ImagePicker.launchCameraAsync({
      mediaTypes: ['images'],
      quality: 0.7,
    });
    if (result.canceled || !result.assets[0]) return;
    const asset = result.assets[0];
    const mime = asset.mimeType || 'image/jpeg';
    const size = asset.fileSize || 0;
    if (!orderIdInput.trim()) {
      setPodMessage('Photo captured! Enter assigned Order UUID to upload to order-evidence.');
      return;
    }
    let evidenceId: string;
    try {
      evidenceId = generateUuidV4();
    } catch (err) {
      setPodMessage((err as Error).message);
      return;
    }
    const up = await uploadDeliveryEvidence({
      orderId: orderIdInput.trim(),
      stage: 'delivery_pod',
      evidenceId,
      uri: asset.uri,
      mimeType: mime,
      sizeBytes: size || 1,
    });
    setPodMessage(up.message);
  }

  function confirmPod() {
    if (!/^\d{4,6}$/.test(otpInput.trim())) {
      setPodMessage('Enter the 4–6 digit customer delivery OTP first.');
      return;
    }
    setPodMessage(
      isDeliverySupabaseConfigured && userId
        ? 'OTP format validated — server verifies OTP before marking assignment completed.'
        : 'OTP validated locally. Sign in with delivery_partner account to submit POD.',
    );
  }

  const pickups = assignments.filter((a) => a.assignment_type === 'pickup');
  const completedPayout = assignments
    .filter((a) => a.status === 'completed')
    .reduce((sum, a) => sum + Number(a.partner_payout_inr ?? 0), 0);

  return (
    <SafeAreaView style={styles.root}>
      <StatusBar style="light" />
      <View style={styles.header}>
        <View style={styles.brandRow}>
          <View style={styles.logo}>
            <Text style={styles.logoText}>P</Text>
          </View>
          <View>
            <Text style={styles.title}>PLAZ Delivery</Text>
            <Text style={styles.subtitle}>Partner Operations App</Text>
          </View>
        </View>
        <View style={styles.availabilityRow}>
          <Text style={styles.availLabel}>{isAvailable ? 'Online' : 'Offline'}</Text>
          <Switch value={isAvailable} onValueChange={(v: boolean) => void handleToggleAvailability(v)} />
        </View>
      </View>

      <ScrollView contentContainerStyle={styles.content}>
        {!isDeliverySupabaseConfigured && (
          <View style={styles.warningCard}>
            <Text style={styles.warningTitle}>Supabase Cloud Not Linked</Text>
            <Text style={styles.bodyText}>
              Set EXPO_PUBLIC_SUPABASE_URL and EXPO_PUBLIC_SUPABASE_ANON_KEY to load live
              assignments from public.delivery_assignments.
            </Text>
          </View>
        )}

        {isDeliverySupabaseConfigured && !userId && (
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

        {loading && <ActivityIndicator color={deliveryTheme.primary} />}
        {dataError && <Text style={styles.errorText}>{dataError}</Text>}

        {tab === 'home' && (
          <View style={styles.card}>
            <Text style={styles.cardTitle}>Today&apos;s Operations</Text>
            <Text style={styles.bodyText}>
              Assignments loaded: {assignments.length} (Pickups: {pickups.length}){'\n'}
              1. Accept seller pickup or hub-to-hub transfer assignments.{'\n'}
              2. Confirm pickup &amp; cold-box integrity.{'\n'}
              3. Confirm collection hub receiving.{'\n'}
              4. Complete last-mile delivery with photo &amp; OTP Proof of Delivery.
            </Text>
          </View>
        )}

        {tab === 'pickups' && (
          <View style={styles.card}>
            <Text style={styles.cardTitle}>Pickup Assignments</Text>
            {pickups.length === 0 ? (
              <Text style={styles.bodyText}>No pickup assignments found for this account.</Text>
            ) : (
              pickups.map((p) => (
                <Text key={p.id} style={styles.bodyText}>
                  Shipment {p.shipment_id.slice(0, 8)} · {p.status} · ₹{Number(p.partner_payout_inr).toFixed(2)}
                </Text>
              ))
            )}
          </View>
        )}

        {tab === 'hubs' && (
          <View style={styles.card}>
            <Text style={styles.cardTitle}>Collection Hub Receiving</Text>
            <Text style={styles.bodyText}>
              Scan shipment tracking numbers at origin/destination hubs to update{' '}
              public.hub_inventory and public.logistics_shipments.
            </Text>
          </View>
        )}

        {tab === 'deliveries' && (
          <View style={styles.card}>
            <Text style={styles.cardTitle}>Proof of Delivery (OTP + Photo)</Text>
            <TextInput
              style={styles.input}
              placeholder="Assigned Order UUID"
              placeholderTextColor={deliveryTheme.muted}
              value={orderIdInput}
              onChangeText={setOrderIdInput}
            />
            <TextInput
              style={styles.input}
              keyboardType="number-pad"
              placeholder="Enter customer delivery OTP"
              placeholderTextColor={deliveryTheme.muted}
              value={otpInput}
              onChangeText={setOtpInput}
            />
            <TouchableOpacity style={styles.button} onPress={captureAndUploadPod}>
              <Text style={styles.buttonText}>Capture &amp; Upload Proof Photo</Text>
            </TouchableOpacity>
            <TouchableOpacity style={styles.button} onPress={confirmPod}>
              <Text style={styles.buttonText}>Validate Proof of Delivery</Text>
            </TouchableOpacity>
            {podMessage && <Text style={styles.infoText}>{podMessage}</Text>}
          </View>
        )}

        {tab === 'earnings' && (
          <View style={styles.card}>
            <Text style={styles.cardTitle}>Earnings &amp; Delivery History</Text>
            <Text style={styles.bodyText}>
              Completed payouts: ₹{completedPayout.toFixed(2)}
            </Text>
            {assignments.length === 0 ? (
              <Text style={styles.bodyText}>No completed assignments yet.</Text>
            ) : (
              assignments.map((a) => (
                <Text key={a.id} style={styles.bodyText}>
                  {a.assignment_type} · {a.status} · ₹{Number(a.partner_payout_inr).toFixed(2)}
                </Text>
              ))
            )}
          </View>
        )}

        {tab === 'profile' && (
          <View style={styles.card}>
            <Text style={styles.cardTitle}>Partner Profile &amp; Vehicle Compliance</Text>
            {profile ? (
              <Text style={styles.bodyText}>
                Code: {profile.partner_code}{'\n'}
                Vehicle: {profile.vehicle_type} · Cold Box: {profile.has_cold_box ? 'Yes' : 'No'}{'\n'}
                Status: {profile.status}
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
  bodyText: { color: deliveryTheme.muted, fontSize: 13, lineHeight: 20 },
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
  buttonText: { color: '#fff', fontWeight: '700', fontSize: 13 },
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
