import React, { useState } from 'react';
import {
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
import { isDeliverySupabaseConfigured } from './src/lib/supabase';
import { generateUuidV4, uploadDeliveryEvidence } from './src/lib/media';
import type { DeliveryTab } from './src/types';
import * as ImagePicker from 'expo-image-picker';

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
      isDeliverySupabaseConfigured
        ? 'POD validation ready — connect assigned shipment ID to submit photo & OTP.'
        : 'OTP validated locally. Configure EXPO_PUBLIC_SUPABASE_URL & ANON_KEY to persist POD.',
    );
  }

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
          <Switch value={isAvailable} onValueChange={setIsAvailable} />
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

        {tab === 'home' && (
          <View style={styles.card}>
            <Text style={styles.cardTitle}>Today&apos;s Operations</Text>
            <Text style={styles.bodyText}>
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
            <Text style={styles.bodyText}>
              No live pickup tasks loaded. Connect Supabase Cloud to query{' '}
              public.delivery_assignments (assignment_type = &apos;pickup&apos;).
            </Text>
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
              Displays completed payouts from public.delivery_assignments.partner_payout_inr once
              signed in against Supabase Cloud.
            </Text>
          </View>
        )}

        {tab === 'profile' && (
          <View style={styles.card}>
            <Text style={styles.cardTitle}>Partner Profile &amp; Vehicle Compliance</Text>
            <Text style={styles.bodyText}>
              Manage partner code, home hub assignment, vehicle registration, and cold-box status
              (public.delivery_partners).
            </Text>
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
