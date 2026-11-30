import { createClient } from '@supabase/supabase-js';
import type { CommerceProvider, Product, Collection, CartLine, ProductImage, ProductVariant, Money } from './types';

const url = import.meta.env.PUBLIC_SUPABASE_URL;
const key = import.meta.env.PUBLIC_SUPABASE_ANON_KEY;
const sb = createClient(url, key);

function toProduct(row: any): Product {
  return {
    id: row.id,
    handle: row.handle,
    title: row.title,
    description: row.description || '',
    images: (row.images || []) as ProductImage[],
    price: { amount: Number(row.price), currency: row.currency || 'VND' },
    compareAtPrice: row.compare_at_price ? { amount: Number(row.compare_at_price), currency: row.currency || 'VND' } : undefined,
    variants: (row.variants || []).map((v: any) => ({
      id: v.id,
      title: v.title,
      price: v.price || { amount: Number(row.price), currency: row.currency || 'VND' },
      available: v.available !== false,
    })) as ProductVariant[],
    tags: row.tags || [],
    collectionHandles: row.category_handles || [],
    condition: row.condition || 'new',
    stockQuantity: row.stock_quantity ?? 0,
  };
}

function toCollection(row: any): Collection {
  return {
    id: row.id,
    handle: row.handle,
    title: row.title,
    description: row.description || '',
    image: row.image_url ? { src: row.image_url, alt: row.title } : undefined,
  };
}

export const supabaseProvider: CommerceProvider = {
  async listProducts(opts = {}) {
    let query = sb.from('products').select('*').eq('status', 'published').order('created_at', { ascending: false });

    if (opts.collection) {
      query = query.contains('category_handles', [opts.collection]);
    }
    if (opts.limit) {
      query = query.limit(opts.limit);
    }

    const { data, error } = await query;
    if (error) { console.error('listProducts error:', error); return []; }
    return (data || []).map(toProduct);
  },

  async getProduct(handle) {
    const { data, error } = await sb.from('products').select('*').eq('handle', handle).eq('status', 'published').single();
    if (error || !data) return null;
    return toProduct(data);
  },

  async listCollections() {
    const { data, error } = await sb.from('categories').select('*').order('sort_order');
    if (error) { console.error('listCollections error:', error); return []; }
    return (data || []).map(toCollection);
  },

  async getCollection(handle) {
    const { data, error } = await sb.from('categories').select('*').eq('handle', handle).single();
    if (error || !data) return null;
    return toCollection(data);
  },

  async checkoutUrl(_lines: CartLine[]) {
    return '/';
  },
};
