import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { describe, expect, it } from 'vitest';

const M48_PATH = resolve(__dirname, '../../../supabase/migrations/00048_partner_registration_role_and_document_scope.sql');
const R48_PATH = resolve(__dirname, '../../../supabase/migrations/rollback/00048_rollback.sql');

describe('F12.15.2 — migration 00048 RBAC contracts', () => {
  it('assigns delivery_partner role atomically after INSERT into delivery_partners', () => {
    const sql = readFileSync(M48_PATH, 'utf8');
    const insertPartnerIdx = sql.indexOf('INSERT INTO public.delivery_partners');
    const insertRoleIdx = sql.indexOf("VALUES (v_actor, 'delivery_partner'::public.plaz_role)");
    expect(insertPartnerIdx).toBeGreaterThan(-1);
    expect(insertRoleIdx).toBeGreaterThan(insertPartnerIdx);
    expect(sql).toContain('ON CONFLICT (user_id, role) DO NOTHING');
    expect(sql).toContain("'pending'::public.account_status, FALSE");
  });

  it('restricts review_seller_document identity scope to super_admin, admin, and finance_manager', () => {
    const sql = readFileSync(M48_PATH, 'utf8');
    expect(sql).toContain("IF v_before.document_scope = 'identity' THEN");
    expect(sql).toContain("public.is_platform_admin()");
    expect(sql).toContain("public.has_role('finance_manager'::public.plaz_role)");
    expect(sql).toContain('Sellers cannot review or approve their own documents.');
    expect(sql).toContain("v_before.scan_status IS DISTINCT FROM 'clean'::public.media_scan_status");
  });

  it('provides clean rollback restoring 00044 and 00047 behavior', () => {
    const rollback = readFileSync(R48_PATH, 'utf8');
    expect(rollback).toContain('CREATE OR REPLACE FUNCTION public.register_delivery_partner');
    expect(rollback).toContain('CREATE OR REPLACE FUNCTION public.review_seller_document');
    expect(rollback).not.toContain("VALUES (v_actor, 'delivery_partner'::public.plaz_role)");
    expect(rollback).not.toContain("IF v_before.document_scope = 'identity' THEN");
  });
});
