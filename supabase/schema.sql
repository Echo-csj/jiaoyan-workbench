-- ============================================================
-- 教研经理工作台 + 教研主管子工作台 · 云端同步数据库结构
-- 项目：复用既有 Supabase 项目（与「数据分析台 / DOS 个人工作台」同一套）
--       项目地址：https://zxemcyngesgxpbevdxsu.supabase.co
-- 模型：每用户整文档（jsonb）+ 邮箱路由桥（下发 / 反馈）
-- 执行方式：Supabase 控制台 → SQL Editor → 粘贴本文件全部 → Run。
--          （可整段反复执行，全部幂等，不会报「已存在」错）
-- ============================================================

-- ------------------------------------------------------------
-- 1) 经理主台：整份大对象（jsonb）
-- ------------------------------------------------------------
create table if not exists jiaoyan_manager_state (
  user_id    uuid primary key references auth.users(id) on delete cascade,
  data       jsonb not null default '{}'::jsonb,
  updated_at timestamptz not null default now()
);

-- ------------------------------------------------------------
-- 2) 主管子台：整份大对象（jsonb）
-- ------------------------------------------------------------
create table if not exists jiaoyan_supervisor_state (
  user_id    uuid primary key references auth.users(id) on delete cascade,
  data       jsonb not null default '{}'::jsonb,
  updated_at timestamptz not null default now()
);

-- ------------------------------------------------------------
-- 3) 下发桥表：经理 → 主管（按邮箱路由，跨用户可见）
--    payload 存整批下发任务 {type, from, date, tasks:[...]}
-- ------------------------------------------------------------
create table if not exists jiaoyan_dispatch (
  id          uuid primary key default gen_random_uuid(),
  from_email  text not null,
  to_email    text not null,
  payload     jsonb not null default '{}'::jsonb,
  status      text not null default 'sent',        -- sent | received
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now()
);

create index if not exists idx_jy_dispatch_to   on jiaoyan_dispatch(to_email, created_at);
create index if not exists idx_jy_dispatch_from on jiaoyan_dispatch(from_email);

-- ------------------------------------------------------------
-- 4) 反馈桥表：主管 → 经理（按邮箱路由，跨用户可见）
--    payload 存主管反馈包 {type, from, date, feedbacks, days, weeks, ...}
-- ------------------------------------------------------------
create table if not exists jiaoyan_feedback (
  id          uuid primary key default gen_random_uuid(),
  from_email  text not null,
  to_email    text not null,
  payload     jsonb not null default '{}'::jsonb,
  status      text not null default 'sent',        -- sent | received
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now()
);

create index if not exists idx_jy_feedback_to   on jiaoyan_feedback(to_email, created_at);
create index if not exists idx_jy_feedback_from on jiaoyan_feedback(from_email);

-- ------------------------------------------------------------
-- 5) 行级安全（RLS）
-- ------------------------------------------------------------
alter table jiaoyan_manager_state    enable row level security;
alter table jiaoyan_supervisor_state enable row level security;
alter table jiaoyan_dispatch         enable row level security;
alter table jiaoyan_feedback         enable row level security;

-- 整文档表：每条数据只能被其主人读写
drop policy if exists "own_row" on jiaoyan_manager_state;
create policy "own_row" on jiaoyan_manager_state
  for all using (auth.uid() = user_id) with check (auth.uid() = user_id);

drop policy if exists "own_row" on jiaoyan_supervisor_state;
create policy "own_row" on jiaoyan_supervisor_state
  for all using (auth.uid() = user_id) with check (auth.uid() = user_id);

-- 下发桥：收件人 / 发件人都能读；只能以自己身份插入
drop policy if exists "disp_read" on jiaoyan_dispatch;
create policy "disp_read" on jiaoyan_dispatch
  for select using (auth.jwt() ->> 'email' in (lower(from_email), lower(to_email)));

drop policy if exists "disp_insert" on jiaoyan_dispatch;
create policy "disp_insert" on jiaoyan_dispatch
  for insert with check (auth.jwt() ->> 'email' = lower(from_email));

drop policy if exists "disp_update" on jiaoyan_dispatch;
create policy "disp_update" on jiaoyan_dispatch
  for update using (auth.jwt() ->> 'email' in (lower(from_email), lower(to_email)));

-- 反馈桥：同上
drop policy if exists "fb_read" on jiaoyan_feedback;
create policy "fb_read" on jiaoyan_feedback
  for select using (auth.jwt() ->> 'email' in (lower(from_email), lower(to_email)));

drop policy if exists "fb_insert" on jiaoyan_feedback;
create policy "fb_insert" on jiaoyan_feedback
  for insert with check (auth.jwt() ->> 'email' = lower(from_email));

drop policy if exists "fb_update" on jiaoyan_feedback;
create policy "fb_update" on jiaoyan_feedback
  for update using (auth.jwt() ->> 'email' in (lower(from_email), lower(to_email)));

-- ------------------------------------------------------------
-- 6) updated_at 自动刷新
-- ------------------------------------------------------------
create or replace function touch_updated_at() returns trigger as $$
begin
  new.updated_at = now();
  return new;
end;
$$ language plpgsql;

drop trigger if exists trg_jy_mgr on jiaoyan_manager_state;
create trigger trg_jy_mgr before update on jiaoyan_manager_state
  for each row execute function touch_updated_at();

drop trigger if exists trg_jy_sup on jiaoyan_supervisor_state;
create trigger trg_jy_sup before update on jiaoyan_supervisor_state
  for each row execute function touch_updated_at();

drop trigger if exists trg_jy_disp on jiaoyan_dispatch;
create trigger trg_jy_disp before update on jiaoyan_dispatch
  for each row execute function touch_updated_at();

drop trigger if exists trg_jy_fb on jiaoyan_feedback;
create trigger trg_jy_fb before update on jiaoyan_feedback
  for each row execute function touch_updated_at();

-- ------------------------------------------------------------
-- 7) 实时推送（跨设备 / 团队近实时同步）——幂等判断，重复执行不报错
-- ------------------------------------------------------------
do $$
begin
  if not exists (select 1 from pg_publication_tables
                 where pubname = 'supabase_realtime' and schemaname = 'public'
                   and tablename = 'jiaoyan_manager_state') then
    alter publication supabase_realtime add table jiaoyan_manager_state;
  end if;
end $$;

do $$
begin
  if not exists (select 1 from pg_publication_tables
                 where pubname = 'supabase_realtime' and schemaname = 'public'
                   and tablename = 'jiaoyan_supervisor_state') then
    alter publication supabase_realtime add table jiaoyan_supervisor_state;
  end if;
end $$;

do $$
begin
  if not exists (select 1 from pg_publication_tables
                 where pubname = 'supabase_realtime' and schemaname = 'public'
                   and tablename = 'jiaoyan_dispatch') then
    alter publication supabase_realtime add table jiaoyan_dispatch;
  end if;
end $$;

do $$
begin
  if not exists (select 1 from pg_publication_tables
                 where pubname = 'supabase_realtime' and schemaname = 'public'
                   and tablename = 'jiaoyan_feedback') then
    alter publication supabase_realtime add table jiaoyan_feedback;
  end if;
end $$;

-- ============================================================
-- 完成。共 4 张表：
--   jiaoyan_manager_state   经理主台整文档
--   jiaoyan_supervisor_state 主管子台整文档
--   jiaoyan_dispatch        经理 → 主管 下发桥
--   jiaoyan_feedback        主管 → 经理 反馈桥
-- 前端 anon key 是公开设计，数据安全靠 RLS（每人只能读写自己的整文档，
-- 桥表只能读写「发件人/收件人是自己邮箱」的行）。
-- ============================================================
