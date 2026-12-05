-- ============================================================
-- Mặt Trời Kiêu Sa — Full Database Schema
-- Run this in Supabase SQL Editor (Dashboard > SQL Editor)
-- Safe to re-run: uses IF NOT EXISTS and DROP IF EXISTS
-- ============================================================

-- Drop existing policies to avoid conflicts on re-run
do $$
declare
  r record;
begin
  for r in (
    select policyname, tablename, schemaname
    from pg_policies
    where schemaname = 'public'
  ) loop
    execute format('drop policy if exists %I on %I.%I', r.policyname, r.schemaname, r.tablename);
  end loop;
end $$;

-- ════════════════════════════════════════════════════════════
-- 1. ADMIN PROFILES
-- ════════════════════════════════════════════════════════════

create table if not exists public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  display_name text,
  avatar_url text,
  is_admin boolean not null default false,
  created_at timestamptz default now()
);

alter table public.profiles enable row level security;

create policy "Anyone can read profiles" on public.profiles
  for select using (true);
create policy "Users can insert own profile" on public.profiles
  for insert with check (auth.uid() = id);
create policy "Users can update own profile" on public.profiles
  for update using (auth.uid() = id);

-- Auto-create profile on signup
create or replace function public.handle_new_user()
returns trigger as $$
begin
  insert into public.profiles (id, display_name, avatar_url)
  values (
    new.id,
    coalesce(new.raw_user_meta_data->>'full_name', new.raw_user_meta_data->>'name', split_part(new.email, '@', 1)),
    new.raw_user_meta_data->>'avatar_url'
  );
  return new;
end;
$$ language plpgsql security definer;

create or replace trigger on_auth_user_created
  after insert on auth.users
  for each row execute function public.handle_new_user();

-- Helper: check if current user is admin
create or replace function public.is_admin()
returns boolean as $$
  select exists(select 1 from public.profiles where id = auth.uid() and is_admin = true);
$$ language sql security definer stable;

-- ════════════════════════════════════════════════════════════
-- 2. CATEGORIES
-- ════════════════════════════════════════════════════════════

create table if not exists public.categories (
  id uuid default gen_random_uuid() primary key,
  handle text unique not null,
  title text not null,
  description text default '',
  image_url text,
  sort_order int default 0,
  created_at timestamptz default now(),
  updated_at timestamptz default now()
);

alter table public.categories enable row level security;

create policy "Anyone can read categories" on public.categories
  for select using (true);
create policy "Admin can insert categories" on public.categories
  for insert with check (public.is_admin());
create policy "Admin can update categories" on public.categories
  for update using (public.is_admin());
create policy "Admin can delete categories" on public.categories
  for delete using (public.is_admin());

-- ════════════════════════════════════════════════════════════
-- 3. PRODUCTS
-- ════════════════════════════════════════════════════════════

create table if not exists public.products (
  id uuid default gen_random_uuid() primary key,
  handle text unique not null,
  title text not null,
  description text default '',
  price numeric not null default 0,
  compare_at_price numeric,
  currency text not null default 'VND',
  category_handles text[] default '{}',
  tags text[] default '{}',
  images jsonb default '[]',
  variants jsonb default '[]',
  stock_quantity int default 0,
  condition text not null default 'new' check (condition in ('new', 'like_new', 'display', 'used')),
  is_featured boolean default false,
  is_bestseller boolean default false,
  status text not null default 'published' check (status in ('draft', 'published', 'archived')),
  created_at timestamptz default now(),
  updated_at timestamptz default now()
);

create index if not exists idx_products_status on public.products(status);
create index if not exists idx_products_handle on public.products(handle);

alter table public.products enable row level security;

create policy "Anyone can read published products" on public.products
  for select using (status = 'published');
create policy "Admin can read all products" on public.products
  for select using (public.is_admin());
create policy "Admin can insert products" on public.products
  for insert with check (public.is_admin());
create policy "Admin can update products" on public.products
  for update using (public.is_admin());
create policy "Admin can delete products" on public.products
  for delete using (public.is_admin());

-- ════════════════════════════════════════════════════════════
-- 3B. ORDERS (đơn hàng — khách gửi, admin duyệt)
-- ════════════════════════════════════════════════════════════

create table if not exists public.orders (
  id uuid default gen_random_uuid() primary key,
  customer_name text not null,
  phone text not null,
  address text not null,
  note text default '',
  items jsonb not null default '[]',
  total numeric not null default 0,
  currency text not null default 'VND',
  status text not null default 'pending' check (status in ('pending', 'approved', 'cancelled')),
  tracking_code text,
  created_at timestamptz default now(),
  updated_at timestamptz default now()
);

create index if not exists idx_orders_status on public.orders(status, created_at desc);

alter table public.orders enable row level security;

-- Khách có thể tạo đơn ở trạng thái chờ duyệt
create policy "Anyone can create pending orders" on public.orders
  for insert with check (status = 'pending');
-- Chỉ admin đọc/sửa/xóa đơn
create policy "Admin can read orders" on public.orders
  for select using (public.is_admin());
create policy "Admin can update orders" on public.orders
  for update using (public.is_admin());
create policy "Admin can delete orders" on public.orders
  for delete using (public.is_admin());

-- Tra cứu đơn công khai: yêu cầu mã có dấu #, chỉ trả về id/status/created_at/total/tracking_code
create or replace function public.lookup_order(code text)
returns table (id uuid, status text, created_at timestamptz, total numeric, tracking_code text)
language plpgsql
security definer
set search_path = public
as $$
declare
  clean text;
begin
  clean := lower(trim(coalesce(code, '')));
  if left(clean, 1) <> '#' then
    return;
  end if;
  clean := substr(clean, 2);
  if clean !~ '^[0-9a-f]{4,32}$' then
    return;
  end if;
  return query
    select o.id, o.status, o.created_at, o.total, o.tracking_code
    from public.orders o
    where o.id::text like clean || '%'
    order by o.created_at desc
    limit 1;
end;
$$;

revoke all on function public.lookup_order(text) from public;
grant execute on function public.lookup_order(text) to anon, authenticated;

-- ════════════════════════════════════════════════════════════
-- 4. STORE CONTENT (key-value for homepage sections)
-- ════════════════════════════════════════════════════════════

-- ════════════════════════════════════════════════════════════
-- 5. SHOP REVIEWS (anonymous — no user_id required)
-- ════════════════════════════════════════════════════════════

create table if not exists public.shop_reviews (
  id uuid default gen_random_uuid() primary key,
  display_name text not null default 'Khách hàng',
  rating smallint not null check (rating >= 1 and rating <= 5),
  title text,
  content text not null check (char_length(content) >= 1),
  images text[] default '{}',
  status text not null default 'pending' check (status in ('pending', 'published', 'rejected', 'hidden')),
  helpful_count int not null default 0,
  fingerprint text,
  ip_hash text,
  created_at timestamptz default now(),
  updated_at timestamptz default now()
);

create index if not exists idx_shop_reviews_status on public.shop_reviews(status, created_at desc);

alter table public.shop_reviews enable row level security;

-- Public: read published reviews only
create policy "Anyone can read published shop reviews" on public.shop_reviews
  for select using (status = 'published');
-- INSERT is handled via Edge Function (not direct client insert)
-- Admin: full access
create policy "Admin can read all shop reviews" on public.shop_reviews
  for select using (public.is_admin());
create policy "Admin can update shop reviews" on public.shop_reviews
  for update using (public.is_admin());
create policy "Admin can delete shop reviews" on public.shop_reviews
  for delete using (public.is_admin());

-- ════════════════════════════════════════════════════════════
-- 6. SHOP REVIEW REPLIES (admin only)
-- ════════════════════════════════════════════════════════════

create table if not exists public.shop_review_replies (
  id uuid default gen_random_uuid() primary key,
  review_id uuid not null references public.shop_reviews(id) on delete cascade,
  admin_id uuid not null references auth.users(id),
  content text not null,
  created_at timestamptz default now()
);

alter table public.shop_review_replies enable row level security;

create policy "Anyone can read review replies" on public.shop_review_replies
  for select using (true);
create policy "Admin can insert review replies" on public.shop_review_replies
  for insert with check (public.is_admin());
create policy "Admin can update review replies" on public.shop_review_replies
  for update using (public.is_admin());
create policy "Admin can delete review replies" on public.shop_review_replies
  for delete using (public.is_admin());

-- ════════════════════════════════════════════════════════════
-- 7. SHOP REVIEW HELPFUL VOTES (anonymous, fingerprint-based)
-- ════════════════════════════════════════════════════════════

create table if not exists public.shop_review_helpful (
  id uuid default gen_random_uuid() primary key,
  review_id uuid not null references public.shop_reviews(id) on delete cascade,
  fingerprint text not null,
  created_at timestamptz default now(),
  unique(review_id, fingerprint)
);

alter table public.shop_review_helpful enable row level security;

create policy "Anyone can read helpful votes" on public.shop_review_helpful
  for select using (true);
-- INSERT via anon: allowed (fingerprint deduplicated)
create policy "Anyone can vote helpful" on public.shop_review_helpful
  for insert with check (true);

-- Auto-update helpful_count
create or replace function public.update_shop_review_helpful_count()
returns trigger as $$
begin
  if TG_OP = 'INSERT' then
    update public.shop_reviews set helpful_count = helpful_count + 1 where id = NEW.review_id;
  elsif TG_OP = 'DELETE' then
    update public.shop_reviews set helpful_count = helpful_count - 1 where id = OLD.review_id;
  end if;
  return null;
end;
$$ language plpgsql security definer;

create trigger on_shop_review_helpful_change
  after insert or delete on public.shop_review_helpful
  for each row execute function public.update_shop_review_helpful_count();


-- ════════════════════════════════════════════════════════════
-- 12. STORAGE BUCKETS
-- ════════════════════════════════════════════════════════════

-- Product images (admin only upload)
insert into storage.buckets (id, name, public) values ('product-images', 'product-images', true)
  on conflict (id) do nothing;

create policy "Anyone can view product images" on storage.objects
  for select using (bucket_id = 'product-images');
create policy "Admin can upload product images" on storage.objects
  for insert with check (bucket_id = 'product-images' and exists(select 1 from public.profiles where id = auth.uid() and is_admin = true));
create policy "Admin can delete product images" on storage.objects
  for delete using (bucket_id = 'product-images' and exists(select 1 from public.profiles where id = auth.uid() and is_admin = true));

-- Review/community images (uploaded via Edge Function)
insert into storage.buckets (id, name, public) values ('user-uploads', 'user-uploads', true)
  on conflict (id) do nothing;

create policy "Anyone can view user uploads" on storage.objects
  for select using (bucket_id = 'user-uploads');
-- Upload is done server-side via Edge Function using service_role key

-- Store content images (admin only)
insert into storage.buckets (id, name, public) values ('store-content', 'store-content', true)
  on conflict (id) do nothing;

create policy "Anyone can view store content images" on storage.objects
  for select using (bucket_id = 'store-content');
create policy "Admin can upload store content images" on storage.objects
  for insert with check (bucket_id = 'store-content' and exists(select 1 from public.profiles where id = auth.uid() and is_admin = true));
create policy "Admin can delete store content images" on storage.objects
  for delete using (bucket_id = 'store-content' and exists(select 1 from public.profiles where id = auth.uid() and is_admin = true));

-- ════════════════════════════════════════════════════════════
-- 13. RATE LIMITING TABLE (for Edge Functions)
-- ════════════════════════════════════════════════════════════

create table if not exists public.rate_limits (
  key text not null,
  window_start timestamptz not null,
  count int not null default 1,
  primary key (key, window_start)
);

alter table public.rate_limits enable row level security;
-- No public access — only used by Edge Functions with service_role

-- Cleanup old rate limit entries (run periodically or via pg_cron)
create or replace function public.cleanup_rate_limits()
returns void as $$
  delete from public.rate_limits where window_start < now() - interval '1 day';
$$ language sql security definer;
