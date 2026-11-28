/**
 * Provider selection — the only place that knows which backend is active.
 *   COMMERCE_PROVIDER=mock      → reads JSON files (default)
 *   COMMERCE_PROVIDER=supabase  → reads from Supabase at build time
 *   COMMERCE_PROVIDER=shopify   → Shopify Storefront API
 */
import type { CommerceProvider } from './types';
import { mockProvider } from './mock';
import { shopifyProvider } from './shopify';
import { supabaseProvider } from './supabase';

const name = import.meta.env.COMMERCE_PROVIDER ?? 'mock';

function pickProvider(): CommerceProvider {
  if (name === 'supabase') return supabaseProvider;
  if (name === 'shopify') return shopifyProvider;
  return mockProvider;
}

export const commerce: CommerceProvider = pickProvider();
export const providerName = name;
export * from './types';
