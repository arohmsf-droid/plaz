import React, { useEffect, useRef, useState } from 'react';
import {
  Modal,
  SafeAreaView,
  StyleSheet,
  Text,
  TouchableOpacity,
  View,
} from 'react-native';
import { CameraView, type BarcodeScanningResult, useCameraPermissions } from 'expo-camera';
import { deliveryTheme } from '../theme';
import { createScanDeduper, parseScannedBarcodePayload } from '../lib/operations';

interface BarcodeScannerModalProps {
  visible: boolean;
  onClose: () => void;
  onTrackingScanned: (trackingNumber: string) => void;
}

const SUPPORTED_BARCODE_TYPES = ['qr', 'code128', 'code39', 'ean13', 'ean8'] as const;

export function BarcodeScannerModal({
  visible,
  onClose,
  onTrackingScanned,
}: BarcodeScannerModalProps) {
  const [permission, requestPermission] = useCameraPermissions();
  const [scanError, setScanError] = useState<string | null>(null);
  const [paused, setPaused] = useState(false);
  const deduperRef = useRef(createScanDeduper(2500));

  useEffect(() => {
    if (!visible) {
      setScanError(null);
      setPaused(false);
      deduperRef.current.reset();
      return;
    }
    if (!permission?.granted && permission?.canAskAgain !== false) {
      void requestPermission();
    }
  }, [visible, permission?.granted, permission?.canAskAgain, requestPermission]);

  function handleBarcodeScanned(result: BarcodeScanningResult) {
    if (paused) return;
    const rawData = result.data ?? '';
    if (!deduperRef.current.shouldAccept(rawData)) return;

    const parsed = parseScannedBarcodePayload(rawData);
    if (!parsed.ok || !parsed.trackingNumber) {
      setScanError(parsed.error ?? 'Unrecognized tracking code.');
      return;
    }

    setPaused(true);
    setScanError(null);
    onTrackingScanned(parsed.trackingNumber);
  }

  return (
    <Modal visible={visible} animationType="slide" onRequestClose={onClose}>
      <SafeAreaView style={styles.root}>
        <View style={styles.header}>
          <Text style={styles.title}>Scan Shipment QR / Barcode</Text>
          <TouchableOpacity style={styles.closeBtn} onPress={onClose}>
            <Text style={styles.closeText}>Close</Text>
          </TouchableOpacity>
        </View>

        {!permission?.granted ? (
          <View style={styles.fallbackBox}>
            <Text style={styles.fallbackTitle}>Camera Permission Required</Text>
            <Text style={styles.fallbackText}>
              Allow camera access to scan PLAZ shipment QR codes and barcodes. You can also close
              this scanner and enter the tracking number manually.
            </Text>
            {permission?.canAskAgain !== false && (
              <TouchableOpacity
                style={styles.primaryBtn}
                onPress={() => void requestPermission()}
              >
                <Text style={styles.btnText}>Grant Camera Permission</Text>
              </TouchableOpacity>
            )}
            <TouchableOpacity style={styles.secondaryBtn} onPress={onClose}>
              <Text style={styles.secondaryText}>Use Manual Entry Instead</Text>
            </TouchableOpacity>
          </View>
        ) : (
          <View style={styles.cameraContainer}>
            <CameraView
              style={StyleSheet.absoluteFillObject}
              facing="back"
              barcodeScannerSettings={{ barcodeTypes: [...SUPPORTED_BARCODE_TYPES] }}
              onBarcodeScanned={paused ? undefined : handleBarcodeScanned}
            />
            <View style={styles.overlay}>
              <View style={styles.reticle} />
              <Text style={styles.hint}>
                Align QR code or barcode (TRK-XXXX) inside the frame.
              </Text>
              {scanError && (
                <View style={styles.errorBanner}>
                  <Text style={styles.errorText}>{scanError}</Text>
                </View>
              )}
              <TouchableOpacity style={styles.secondaryBtn} onPress={onClose}>
                <Text style={styles.secondaryText}>Cancel / Enter Manually</Text>
              </TouchableOpacity>
            </View>
          </View>
        )}
      </SafeAreaView>
    </Modal>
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
  title: { color: deliveryTheme.text, fontSize: 15, fontWeight: '700' },
  closeBtn: {
    borderWidth: 1,
    borderColor: deliveryTheme.border,
    borderRadius: 8,
    paddingHorizontal: 12,
    paddingVertical: 6,
  },
  closeText: { color: deliveryTheme.text, fontSize: 12, fontWeight: '600' },
  fallbackBox: {
    flex: 1,
    padding: 24,
    justifyContent: 'center',
    gap: 14,
  },
  fallbackTitle: { color: deliveryTheme.text, fontSize: 17, fontWeight: '700', textAlign: 'center' },
  fallbackText: { color: deliveryTheme.muted, fontSize: 13, lineHeight: 20, textAlign: 'center' },
  cameraContainer: { flex: 1, position: 'relative' },
  overlay: {
    flex: 1,
    alignItems: 'center',
    justifyContent: 'flex-end',
    padding: 24,
    gap: 14,
    backgroundColor: 'rgba(6,17,33,0.28)',
  },
  reticle: {
    position: 'absolute',
    top: '28%',
    width: 240,
    height: 240,
    borderWidth: 2,
    borderColor: deliveryTheme.sky,
    borderRadius: 16,
  },
  hint: { color: '#fff', fontSize: 13, fontWeight: '600', textAlign: 'center' },
  errorBanner: {
    backgroundColor: 'rgba(190,18,60,0.9)',
    borderRadius: 10,
    paddingHorizontal: 14,
    paddingVertical: 8,
  },
  errorText: { color: '#fff', fontSize: 12, textAlign: 'center' },
  primaryBtn: {
    backgroundColor: deliveryTheme.primary,
    borderRadius: 10,
    paddingVertical: 12,
    alignItems: 'center',
  },
  btnText: { color: '#fff', fontWeight: '700', fontSize: 13 },
  secondaryBtn: {
    borderWidth: 1,
    borderColor: deliveryTheme.border,
    backgroundColor: deliveryTheme.surface,
    borderRadius: 10,
    paddingHorizontal: 18,
    paddingVertical: 12,
    alignItems: 'center',
  },
  secondaryText: { color: deliveryTheme.text, fontSize: 13, fontWeight: '600' },
});
