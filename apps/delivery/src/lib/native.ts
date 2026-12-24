import * as Location from 'expo-location';
import * as Network from 'expo-network';
import { Camera } from 'expo-camera';
import { validateGpsCoordinates } from './operations';
import type { GpsCoordinates } from '../types';

export interface NativeGpsCaptureResult {
  ok: boolean;
  coords?: GpsCoordinates;
  warning?: string;
  error?: string;
  permissionDenied?: boolean;
}

export interface DeviceConnectivityState {
  online: boolean;
  isInternetReachable: boolean | null;
  type: string;
}

/**
 * Requests foreground camera permission at runtime.
 */
export async function requestCameraPermission(): Promise<{
  granted: boolean;
  canAskAgain: boolean;
}> {
  const res = await Camera.requestCameraPermissionsAsync();
  return { granted: res.granted, canAskAgain: res.canAskAgain };
}

/**
 * Captures a fresh GPS position from the Android/iOS device using expo-location.
 * Strictly fails closed when permission is denied or location services are unavailable.
 * Never fabricates fallback coordinates and never reuses a cached previous location.
 */
export async function captureDeviceGpsLocation(): Promise<NativeGpsCaptureResult> {
  try {
    const perm = await Location.requestForegroundPermissionsAsync();
    if (!perm.granted) {
      return {
        ok: false,
        permissionDenied: true,
        error: 'Foreground location permission denied. Grant location access to complete POD.',
      };
    }

    const servicesEnabled = await Location.hasServicesEnabledAsync();
    if (!servicesEnabled) {
      return {
        ok: false,
        error: 'Device location services (GPS) are turned off. Enable GPS and retry.',
      };
    }

    const position = await Location.getCurrentPositionAsync({
      accuracy: Location.Accuracy.High,
    });

    const rawAccuracy =
      typeof position.coords.accuracy === 'number' && Number.isFinite(position.coords.accuracy)
        ? position.coords.accuracy
        : undefined;

    const validation = validateGpsCoordinates(
      position.coords.latitude,
      position.coords.longitude,
      rawAccuracy,
    );

    if (!validation.valid || !validation.coords) {
      return {
        ok: false,
        error: validation.error ?? 'Device returned invalid GPS coordinates.',
      };
    }

    const deviceIso =
      typeof position.timestamp === 'number' && Number.isFinite(position.timestamp)
        ? new Date(position.timestamp).toISOString()
        : new Date().toISOString();

    return {
      ok: true,
      coords: {
        ...validation.coords,
        capturedAt: deviceIso,
      },
      warning: validation.warning,
    };
  } catch (err) {
    return {
      ok: false,
      error: (err as Error).message || 'Unable to capture device GPS position.',
    };
  }
}

/**
 * Reads current native network connectivity state via expo-network.
 */
export async function getDeviceConnectivity(): Promise<DeviceConnectivityState> {
  try {
    const state = await Network.getNetworkStateAsync();
    const online = Boolean(state.isConnected) && state.isInternetReachable !== false;
    return {
      online,
      isInternetReachable: state.isInternetReachable ?? null,
      type: String(state.type ?? 'UNKNOWN'),
    };
  } catch {
    return { online: true, isInternetReachable: null, type: 'UNKNOWN' };
  }
}
