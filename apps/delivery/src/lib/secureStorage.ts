import * as SecureStore from 'expo-secure-store';

export interface SecureKeyValueStore {
  getItemAsync(key: string): Promise<string | null>;
  setItemAsync(key: string, value: string): Promise<void>;
  deleteItemAsync(key: string): Promise<void>;
}

export interface SupabaseAuthStorageAdapter {
  getItem(key: string): Promise<string | null>;
  setItem(key: string, value: string): Promise<void>;
  removeItem(key: string): Promise<void>;
}

/**
 * Android Keystore-backed expo-secure-store limits individual values (~2 KB).
 * Split larger Supabase session payloads into deterministic chunks safely.
 */
const CHUNK_SIZE = 1800;
const CHUNK_COUNT_SUFFIX = '__chunks';
const chunkKey = (key: string, index: number) => `${key}__chunk_${index}`;

async function cleanupChunks(store: SecureKeyValueStore, key: string): Promise<void> {
  const rawCount = await store.getItemAsync(`${key}${CHUNK_COUNT_SUFFIX}`);
  if (!rawCount) return;
  const count = Number.parseInt(rawCount, 10);
  if (Number.isFinite(count) && count > 0) {
    for (let i = 0; i < count; i += 1) {
      await store.deleteItemAsync(chunkKey(key, i));
    }
  }
  await store.deleteItemAsync(`${key}${CHUNK_COUNT_SUFFIX}`);
}

/**
 * Creates a Supabase-compatible async storage adapter backed by SecureStore.
 * Never logs key contents, tokens, or credentials on error.
 */
export function createSecureAuthStorage(
  store: SecureKeyValueStore,
): SupabaseAuthStorageAdapter {
  return {
    async getItem(key: string): Promise<string | null> {
      try {
        const rawCount = await store.getItemAsync(`${key}${CHUNK_COUNT_SUFFIX}`);
        if (rawCount) {
          const count = Number.parseInt(rawCount, 10);
          if (!Number.isFinite(count) || count <= 0 || count > 32) {
            return null;
          }
          const parts: string[] = [];
          for (let i = 0; i < count; i += 1) {
            const part = await store.getItemAsync(chunkKey(key, i));
            if (part === null) {
              // Fail closed on partial/corrupted chunk sequence
              return null;
            }
            parts.push(part);
          }
          return parts.join('');
        }
        return await store.getItemAsync(key);
      } catch {
        // Never expose credentials or raw storage exception details
        return null;
      }
    },

    async setItem(key: string, value: string): Promise<void> {
      try {
        await cleanupChunks(store, key);
        if (value.length <= CHUNK_SIZE) {
          await store.setItemAsync(key, value);
          return;
        }
        const totalChunks = Math.ceil(value.length / CHUNK_SIZE);
        for (let i = 0; i < totalChunks; i += 1) {
          const slice = value.slice(i * CHUNK_SIZE, (i + 1) * CHUNK_SIZE);
          await store.setItemAsync(chunkKey(key, i), slice);
        }
        await store.deleteItemAsync(key);
        await store.setItemAsync(`${key}${CHUNK_COUNT_SUFFIX}`, String(totalChunks));
      } catch {
        throw new Error('Secure authentication storage write failed.');
      }
    },

    async removeItem(key: string): Promise<void> {
      try {
        await cleanupChunks(store, key);
        await store.deleteItemAsync(key);
      } catch {
        throw new Error('Secure authentication storage cleanup failed.');
      }
    },
  };
}

export const expoSecureAuthStorage = createSecureAuthStorage({
  getItemAsync: (key) => SecureStore.getItemAsync(key),
  setItemAsync: (key, value) => SecureStore.setItemAsync(key, value),
  deleteItemAsync: (key) => SecureStore.deleteItemAsync(key),
});
