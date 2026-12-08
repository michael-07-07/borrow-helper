-- =============================================================
-- 借還小管家：社團器材借用逾期提醒網站  Supabase 資料庫設定
-- 用法：Supabase → SQL Editor → 全選貼上 → Run
-- 成功會看到「Success. No rows returned」，Table Editor 會出現三個資料表：
--   admins（管理員）、equipment（器材）、borrow_records（借用紀錄）
-- 這份 SQL 可以重複執行，不會產生重複資料。
-- =============================================================

-- 1. 管理員：只有列在這裡的帳號能看、能改借用紀錄
create table if not exists public.admins (
  user_id    uuid primary key references auth.users (id) on delete cascade,
  note       text,
  created_at timestamptz not null default now()
);

-- 2. 器材清單
create table if not exists public.equipment (
  id         bigint generated always as identity primary key,
  name       text not null unique,
  created_at timestamptz not null default now()
);

-- 3. 借用紀錄
--    依企劃書規則：借用編號重複、日期空白、借用日晚於歸還日、已歸還未填
--    都不在資料庫擋掉，而是由網站標成「資料待檢查」交給幹部確認。
create table if not exists public.borrow_records (
  id            bigint generated always as identity primary key,
  record_no     text not null,                                   -- 借用編號，例如 B001
  borrower_code text not null
                check (borrower_code ~ '^[A-Z][0-9]{2}$'),       -- 只收 A01 這類代號，不收真名電話
  equipment_id  bigint not null references public.equipment (id),
  borrow_date   date,                                            -- 借用日期
  due_date      date,                                            -- 預計歸還日期
  returned      boolean default false,                           -- 已歸還（空白 = 資料待檢查）
  created_at    timestamptz not null default now()
);

-- 判斷「目前登入的人是不是管理員」
create or replace function public.is_admin()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (select 1 from public.admins where user_id = auth.uid());
$$;
revoke execute on function public.is_admin() from public, anon;
grant execute on function public.is_admin() to authenticated;

-- 4. 權限（Row Level Security）：沒登入的人什麼都看不到
alter table public.admins         enable row level security;
alter table public.equipment      enable row level security;
alter table public.borrow_records enable row level security;

drop policy if exists "admins see own row" on public.admins;
create policy "admins see own row" on public.admins
  for select to authenticated
  using (user_id = auth.uid());

drop policy if exists "admins read equipment" on public.equipment;
create policy "admins read equipment" on public.equipment
  for select to authenticated
  using (public.is_admin());

drop policy if exists "admins manage records" on public.borrow_records;
create policy "admins manage records" on public.borrow_records
  for all to authenticated
  using (public.is_admin())
  with check (public.is_admin());

revoke all on public.admins, public.equipment, public.borrow_records from anon;
grant select on public.admins, public.equipment to authenticated;
grant select, insert, update, delete on public.borrow_records to authenticated;
grant usage, select on all sequences in schema public to authenticated;

-- 5. 器材與虛構測試資料（附錄 A 的測試案例，只用代號）
insert into public.equipment (name) values
  ('相機'), ('錄音筆'), ('投影機'), ('腳架'), ('麥克風'), ('平板電腦')
on conflict (name) do nothing;

insert into public.borrow_records (record_no, borrower_code, equipment_id, borrow_date, due_date, returned)
select v.record_no, v.borrower_code, e.id, v.borrow_date::date, v.due_date::date, v.returned
from (values
  ('B001', 'A01', '相機',     '2026-10-20', '2026-10-26', false),  -- 逾期未還 → 待提醒
  ('B002', 'A02', '錄音筆',   '2026-10-22', '2026-10-29', false),  -- 未到期 → 不需提醒
  ('B003', 'A03', '投影機',   '2026-10-18', '2026-10-25', true ),  -- 逾期但已還 → 不需提醒
  ('B004', 'A04', '腳架',     '2026-10-25', '2026-10-27', false),  -- 當天到期 → 今日到期
  ('B005', 'A05', '麥克風',   '2026-10-24', null,         false),  -- 歸還日空白 → 資料待檢查
  ('B006', 'A01', '平板電腦', '2026-10-28', '2026-10-26', false),  -- 借用日晚於歸還日 → 資料待檢查
  ('B007', 'A02', '相機',     '2026-10-21', '2026-10-24', null ),  -- 已歸還沒填 → 資料待檢查
  ('B008', 'A03', '錄音筆',   '2026-10-15', '2026-10-20', false),  -- 編號重複 → 資料待檢查
  ('B008', 'A04', '腳架',     '2026-10-23', '2026-10-30', false)   -- 編號重複 → 資料待檢查
) as v(record_no, borrower_code, equipment, borrow_date, due_date, returned)
join public.equipment e on e.name = v.equipment
where not exists (select 1 from public.borrow_records);

-- =============================================================
-- 6. 設定管理員（建立帳號之後才做）
--    Authentication → Users → Add user 建立你的帳號密碼 → 複製 UID
--    把下面的 0000… 換成你的 UID，刪掉最前面的「-- 」，只選取這一行再 Run
-- =============================================================
-- insert into public.admins (user_id, note) values ('00000000-0000-0000-0000-000000000000', '社團器材管理員') on conflict do nothing;
-- 7. 訪客唯讀：資料都是虛構代號，開放所有人「只看」，新增／修改／刪除仍限管理員
drop policy if exists "public read equipment" on public.equipment;
create policy "public read equipment" on public.equipment for select to anon, authenticated using (true);
drop policy if exists "public read records" on public.borrow_records;
create policy "public read records" on public.borrow_records for select to anon, authenticated using (true);
grant select on public.equipment, public.borrow_records to anon;
