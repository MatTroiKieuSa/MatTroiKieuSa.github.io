/**
 * Migrate existing JSON products & collections to Supabase.
 * Run: npx tsx scripts/migrate-to-supabase.ts
 *
 * Requires: PUBLIC_SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY in .env
 * (service_role key needed to bypass RLS for insert)
 */
import { createClient } from '@supabase/supabase-js';
import { readFileSync, readdirSync } from 'fs';
import { join } from 'path';
import 'dotenv/config';

const url = process.env.PUBLIC_SUPABASE_URL;
const key = process.env.SUPABASE_SERVICE_ROLE_KEY;

if (!url || !key) {
  console.error('Missing PUBLIC_SUPABASE_URL or SUPABASE_SERVICE_ROLE_KEY in .env');
  console.error('Add SUPABASE_SERVICE_ROLE_KEY=<your-service-role-key> to .env (temporarily, for migration only)');
  process.exit(1);
}

const supabase = createClient(url, key);

async function migrateCollections() {
  const dir = join(process.cwd(), 'src/data/collections');
  const files = readdirSync(dir).filter(f => f.endsWith('.json'));

  console.log(`Found ${files.length} collections`);

  for (const file of files) {
    const data = JSON.parse(readFileSync(join(dir, file), 'utf-8'));
    const row = {
      handle: data.handle,
      title: data.title,
      description: data.description || '',
      image_url: data.image?.src || null,
    };

    const { error } = await supabase.from('categories').upsert(row, { onConflict: 'handle' });
    if (error) console.error(`  ❌ ${file}:`, error.message);
    else console.log(`  ✅ ${data.handle}`);
  }
}

async function migrateProducts() {
  const dir = join(process.cwd(), 'src/data/products');
  const files = readdirSync(dir).filter(f => f.endsWith('.json'));

  console.log(`Found ${files.length} products`);

  for (const file of files) {
    const data = JSON.parse(readFileSync(join(dir, file), 'utf-8'));
    const row = {
      handle: data.handle,
      title: data.title,
      description: data.description || '',
      price: data.price?.amount || 0,
      compare_at_price: data.compareAtPrice?.amount || null,
      currency: data.price?.currency || 'VND',
      category_handles: data.collectionHandles || [],
      tags: data.tags || [],
      images: data.images || [],
      variants: (data.variants || []).map((v: any) => ({
        id: v.id,
        title: v.title,
        price: v.price,
        available: v.available !== false,
      })),
      status: 'published',
    };

    const { error } = await supabase.from('products').upsert(row, { onConflict: 'handle' });
    if (error) console.error(`  ❌ ${file}:`, error.message);
    else console.log(`  ✅ ${data.handle}`);
  }
}

async function main() {
  console.log('🚀 Migrating to Supabase...\n');
  console.log('── Collections ──');
  await migrateCollections();
  console.log('\n── Products ──');
  await migrateProducts();
  console.log('\n✅ Migration complete!');
}

main().catch(console.error);
