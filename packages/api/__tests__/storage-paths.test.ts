import { describe, expect, it } from 'vitest';
import { mediaPathBuilders } from '@plaz/validation';

const SELLER = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
const PRODUCT = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb';
const RECORD = 'cccccccc-cccc-4ccc-8ccc-cccccccccccc';

describe('canonical storage path builders', () => {
  it('separates private originals from customer disclosure copies', () => {
    const orig = mediaPathBuilders.verificationSellerDoc(SELLER, RECORD, 'pdf');
    const disc = mediaPathBuilders.customerDisclosure(SELLER, RECORD, 'pdf');
    expect(orig).toBe(`${SELLER}/originals/seller_docs/${RECORD}.pdf`);
    expect(disc).toBe(`${SELLER}/disclosures/${RECORD}.pdf`);
    expect(orig).not.toEqual(disc);
  });

  it('separates staging product images from published CDN paths', () => {
    const staging = mediaPathBuilders.productStaging(SELLER, PRODUCT, RECORD, 'jpg');
    const pub = mediaPathBuilders.productPublished(PRODUCT, RECORD, false);
    const thumb = mediaPathBuilders.productPublished(PRODUCT, RECORD, true);
    expect(staging.startsWith(`${SELLER}/${PRODUCT}/`)).toBe(true);
    expect(pub).toBe(`${PRODUCT}/${RECORD}.webp`);
    expect(thumb).toBe(`${PRODUCT}/${RECORD}_thumb.webp`);
  });
});
