import { describe, expect, it } from 'vitest';
import {
  canAccessScannedFile,
  detectMimeFromMagicBytes,
  disclosureScopeSchema,
  isSafeStoragePath,
  isValidUuidV4,
  mediaPathBuilders,
  resolveSafeExtension,
  validateFileSizeAndType,
} from '../src';

const UUID_A = '11111111-1111-4111-8111-111111111111';
const UUID_B = '22222222-2222-4222-8222-222222222222';
const UUID_C = '33333333-3333-4333-8333-333333333333';

describe('media validation & security rules (00015)', () => {
  it('rejects video uploads in all forms', () => {
    expect(resolveSafeExtension('clip.mp4', 'video/mp4', true).ok).toBe(false);
    expect(resolveSafeExtension('clip.mov', 'image/jpeg', true).ok).toBe(false);
    expect(resolveSafeExtension('clip.webm', 'video/webm', false).ok).toBe(false);
  });

  it('rejects PDFs when allowPdf is false and rejects suspicious double extensions', () => {
    expect(resolveSafeExtension('doc.pdf', 'application/pdf', false).ok).toBe(false);
    expect(resolveSafeExtension('cert.pdf', 'application/pdf', true).ok).toBe(true);
    expect(resolveSafeExtension('report.php.jpg', 'image/jpeg', true).ok).toBe(false);
  });

  it('enforces size limits and rejects empty files', () => {
    expect(
      validateFileSizeAndType({
        fileName: 'photo.jpg',
        mimeType: 'image/jpeg',
        sizeBytes: 0,
        maxBytes: 5 * 1024 * 1024,
        allowPdf: false,
      }).ok,
    ).toBe(false);

    expect(
      validateFileSizeAndType({
        fileName: 'huge.png',
        mimeType: 'image/png',
        sizeBytes: 6 * 1024 * 1024,
        maxBytes: 5 * 1024 * 1024,
        allowPdf: false,
      }).ok,
    ).toBe(false);
  });

  it('detects magic bytes accurately and rejects spoofed headers', () => {
    expect(detectMimeFromMagicBytes(new Uint8Array([0xff, 0xd8, 0xff, 0xe0]))).toBe('image/jpeg');
    expect(
      detectMimeFromMagicBytes(new Uint8Array([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a])),
    ).toBe('image/png');
    expect(
      detectMimeFromMagicBytes(new Uint8Array([0x25, 0x50, 0x44, 0x46, 0x2d, 0x31])),
    ).toBe('application/pdf');
    expect(
      detectMimeFromMagicBytes(
        new Uint8Array([0x52, 0x49, 0x46, 0x46, 0, 0, 0, 0, 0x57, 0x45, 0x42, 0x50]),
      ),
    ).toBe('image/webp');
    // Fake MP4 / executable bytes
    expect(detectMimeFromMagicBytes(new Uint8Array([0x00, 0x00, 0x00, 0x18, 0x66, 0x74, 0x79, 0x70]))).toBeNull();
  });

  it('enforces safe UUID storage paths and blocks traversal / raw filenames', () => {
    expect(isSafeStoragePath(mediaPathBuilders.orderEvidence(UUID_A, 'delivery_pod', UUID_B, 'jpg'))).toBe(true);
    expect(isSafeStoragePath(mediaPathBuilders.customerDisclosure(UUID_A, UUID_B, 'pdf'))).toBe(true);
    expect(isSafeStoragePath(`${UUID_A}/../secret.pdf`)).toBe(false);
    expect(isSafeStoragePath(`${UUID_A}/my file.pdf`)).toBe(false);
    expect(isSafeStoragePath(`/leading/${UUID_A}.jpg`)).toBe(false);
  });

  it('validates RFC 4122 UUID v4 format and rejects Date.now pseudo-UUIDs for order evidence paths', () => {
    const validV4 = '550e8400-e29b-41d4-a716-446655440000';
    const brokenDateNowId = `${1734785000000}-0000-4000-8000-000000000000`.slice(0, 36);
    const dbExactOrderEvidenceRegex =
      /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\/(packing|dispatch|hub_receiving|delivery_pod|damage|complaint|return_refund)\/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.(pdf|jpg|jpeg|png|webp)$/;

    expect(isValidUuidV4(validV4)).toBe(true);
    expect(isValidUuidV4(brokenDateNowId)).toBe(false);
    expect(
      dbExactOrderEvidenceRegex.test(mediaPathBuilders.orderEvidence(UUID_A, 'delivery_pod', validV4, 'jpg')),
    ).toBe(true);
    expect(
      dbExactOrderEvidenceRegex.test(
        mediaPathBuilders.orderEvidence(UUID_A, 'delivery_pod', brokenDateNowId, 'jpg'),
      ),
    ).toBe(false);
  });

  it('fails closed on pending, quarantined, or scan_failed files', () => {
    expect(canAccessScannedFile('clean')).toBe(true);
    expect(canAccessScannedFile('pending')).toBe(false);
    expect(canAccessScannedFile('quarantined')).toBe(false);
    expect(canAccessScannedFile('scan_failed')).toBe(false);
  });

  it('blocks identity/private_legal disclosures and FSSAI product/batch mislabelling', () => {
    expect(
      disclosureScopeSchema.safeParse({
        sourceTable: 'seller_documents',
        sourceScope: 'other_verification',
        sellerId: UUID_A,
        documentScope: 'identity',
      }).success,
    ).toBe(false);

    expect(
      disclosureScopeSchema.safeParse({
        sourceTable: 'seller_documents',
        sourceScope: 'seller_premises_fssai',
        sellerId: UUID_A,
        productId: UUID_B,
      }).success,
    ).toBe(false);

    expect(
      disclosureScopeSchema.safeParse({
        sourceTable: 'lab_reports',
        sourceScope: 'batch_lab_report',
        sellerId: UUID_A,
        productId: UUID_B,
        batchId: UUID_C,
      }).success,
    ).toBe(true);
  });
});
