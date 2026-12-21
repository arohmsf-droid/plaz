import { describe, expect, it } from 'vitest';
import { DISCLOSURE_SCOPE_DISCLAIMERS } from '@plaz/types';

describe('verification transparency disclosure disclaimers', () => {
  it('explicitly clarifies FSSAI covers licensed premises, not batch lab testing', () => {
    expect(DISCLOSURE_SCOPE_DISCLAIMERS.seller_premises_fssai.toLowerCase()).toContain('premises');
    expect(DISCLOSURE_SCOPE_DISCLAIMERS.seller_premises_fssai.toLowerCase()).toContain('does not prove');
  });

  it('explicitly clarifies Organic is separate from Gold', () => {
    expect(DISCLOSURE_SCOPE_DISCLAIMERS.organic_cert_scope.toLowerCase()).toContain('separate from the gold');
  });
});
