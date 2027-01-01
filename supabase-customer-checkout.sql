-- بانوی ایرانی: ثبت مشتری هنگام تسویه صندوق
-- این اسکریپت را یک‌بار در Supabase SQL Editor اجرا کنید.
create table if not exists public.cafe_customers (
  id uuid primary key default gen_random_uuid(),
  full_name text,
  phone text not null unique,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint cafe_customers_phone_length check (length(regexp_replace(phone, '\\D', '', 'g')) between 10 and 15)
);

alter table public.table_sessions
  add column if not exists customer_id uuid references public.cafe_customers(id) on delete set null;

create index if not exists table_sessions_customer_id_idx
  on public.table_sessions(customer_id);

alter table public.cafe_customers enable row level security;

drop policy if exists "cafe staff read customers" on public.cafe_customers;
create policy "cafe staff read customers"
on public.cafe_customers for select to authenticated
using (
  public.has_cafe_role('admin')
  or public.has_cafe_role('cashier')
);

create or replace function public.settle_table_session_with_customer(
  p_session_id uuid,
  p_customer_name text,
  p_customer_phone text
) returns bigint
language plpgsql
security definer
set search_path = public
as $$
declare
  v_customer_id uuid;
  v_phone text;
  v_amount bigint;
begin
  if not (public.has_cafe_role('admin') or public.has_cafe_role('cashier')) then
    raise exception 'not authorized';
  end if;

  v_phone := regexp_replace(coalesce(p_customer_phone, ''), '\\D', '', 'g');
  if length(v_phone) < 10 or length(v_phone) > 15 then
    raise exception 'invalid customer phone';
  end if;

  insert into public.cafe_customers(full_name, phone, updated_at)
  values (nullif(trim(coalesce(p_customer_name, '')), ''), v_phone, now())
  on conflict (phone) do update
    set full_name = coalesce(nullif(trim(excluded.full_name), ''), cafe_customers.full_name),
        updated_at = now()
  returning id into v_customer_id;

  update public.table_sessions
    set customer_id = v_customer_id
    where id = p_session_id and status = 'open';

  if not found then
    raise exception 'session not found or already closed';
  end if;

  v_amount := public.settle_table_session(p_session_id);
  return v_amount;
end;
$$;

revoke all on function public.settle_table_session_with_customer(uuid,text,text) from public, anon;
grant execute on function public.settle_table_session_with_customer(uuid,text,text) to authenticated;
