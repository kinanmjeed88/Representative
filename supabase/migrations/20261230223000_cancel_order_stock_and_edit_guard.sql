-- Cancelling an invoice returns its items to stock, and reactivating it
-- reserves them again atomically. The stock guard in restore_order_stock
-- also prevents double restoration if a cancelled invoice is edited or deleted.

create or replace function public.restore_order_stock(p_order_id uuid)
returns void
language plpgsql security definer
set search_path = public, pg_temp
as $function$
declare
  v_store uuid;
  v_item record;
begin
  -- A cancelled invoice has already returned its quantities to stock.
  if exists (
    select 1 from public.orders
    where id = p_order_id and status = 'cancelled'
  ) then
    return;
  end if;
  select store_id into v_store from public.orders where id = p_order_id;
  if v_store is null then
    return;
  end if;
  for v_item in
    select product_id, quantity
    from public.order_items
    where order_id = p_order_id
  loop
    if v_item.product_id is not null then
      update public.products
      set stock = stock + v_item.quantity
      where id = v_item.product_id and store_id = v_store;
    end if;
  end loop;
end;
$function$;

create or replace function public.update_order_status(p_order_id uuid, p_status text)
returns void
language plpgsql security definer
set search_path = public, pg_temp
as $function$
declare
  v_store uuid := public.current_main_id();
  v_order public.orders%rowtype;
  v_item record;
begin
  if v_store is null or not public.current_is_main() then
    raise exception 'فقط الحساب الرئيسي يمكن أن يحدّث الحالة' using errcode = '42501';
  end if;
  if p_status not in ('pending', 'confirmed', 'delivered', 'cancelled') then
    raise exception 'حالة غير صالحة';
  end if;
  select * into v_order
  from public.orders
  where id = p_order_id and store_id = v_store
  for update;
  if not found then
    raise exception 'الفاتورة غير موجودة';
  end if;
  if v_order.status = p_status then
    return;
  end if;

  if p_status = 'cancelled' then
    perform public.restore_order_stock(p_order_id);
  elsif v_order.status = 'cancelled' then
    -- Reactivating a cancelled invoice reserves its items again; if stock is
    -- no longer sufficient the entire status change rolls back.
    for v_item in
      select product_id, quantity
      from public.order_items
      where order_id = p_order_id and store_id = v_store
      order by id
    loop
      if v_item.product_id is not null then
        update public.products
        set stock = stock - v_item.quantity
        where id = v_item.product_id and store_id = v_store
          and stock >= v_item.quantity;
        if not found then
          raise exception 'المخزون غير كافٍ لإعادة تفعيل الفاتورة';
        end if;
      end if;
    end loop;
  end if;

  update public.orders set status = p_status where id = p_order_id;
end;
$function$;

-- Editing a cancelled invoice would otherwise deduct stock while leaving the
-- invoice cancelled (restore_order_stock is a no-op for cancelled invoices).
create or replace function public.update_order(
  p_order_id uuid,
  p_customer_name text,
  p_customer_phone text default '',
  p_customer_location text default '',
  p_notes text default '',
  p_items jsonb default '[]'::jsonb,
  p_customer_id uuid default null
)
returns uuid
language plpgsql security definer
set search_path = public, pg_temp
as $function$
declare
  v_uid uuid := auth.uid();
  v_store uuid := public.current_main_id();
  v_profile public.profiles%rowtype;
  v_order public.orders%rowtype;
  v_customer public.customers%rowtype;
  v_customer_id uuid;
  v_name text;
  v_phone text;
  v_location text;
  v_old_item_ids uuid[];
  v_total numeric := 0;
  v_item jsonb;
  v_product public.products%rowtype;
  v_product_id uuid;
  v_qty_numeric numeric;
  v_qty integer;
  v_subtotal numeric;
begin
  if v_uid is null or v_store is null then
    raise exception 'حساب غير نشط أو غير مرتبط بمتجر' using errcode = '42501';
  end if;
  select * into v_profile
  from public.profiles
  where id = v_uid and is_active = true and deleted_at is null;
  if not found then
    raise exception 'الملف الشخصي غير موجود' using errcode = '42501';
  end if;
  if v_profile.role <> 'main'
     and not coalesce((v_profile.permissions ->> 'can_edit_orders')::boolean, false) then
    raise exception 'لا تملك صلاحية تعديل الفواتير' using errcode = '42501';
  end if;

  select * into v_order
  from public.orders
  where id = p_order_id and store_id = v_store
  for update;
  if not found then
    raise exception 'الفاتورة غير موجودة في هذا المتجر' using errcode = '42501';
  end if;
  if v_order.status = 'cancelled' then
    raise exception 'لا يمكن تعديل فاتورة ملغاة';
  end if;
  if p_items is null or jsonb_typeof(p_items) <> 'array'
     or jsonb_array_length(p_items) = 0 or jsonb_array_length(p_items) > 200 then
    raise exception 'أضف من مادة واحدة إلى 200 مادة';
  end if;

  v_customer_id := null;
  if p_customer_id is not null then
    select * into v_customer
    from public.customers
    where id = p_customer_id and store_id = v_store
    for update;
    if not found then
      raise exception 'الزبون غير موجود في هذا المتجر' using errcode = '42501';
    end if;
    v_customer_id := v_customer.id;
    v_name := v_customer.name;
    v_phone := coalesce(v_customer.phone, '');
    v_location := coalesce(v_customer.location, '');
  else
    -- Null is an explicit manual-snapshot edit in this RPC. The Flutter
    -- screen passes the selected customer UUID whenever one is linked.
    v_name := coalesce(btrim(p_customer_name), '');
    v_phone := coalesce(btrim(p_customer_phone), '');
    v_location := coalesce(btrim(p_customer_location), '');
  end if;
  if v_name = '' or char_length(v_name) > 200 then
    raise exception 'اسم الزبون مطلوب ولا يزيد عن 200 حرف';
  end if;
  if char_length(v_phone) > 50 or char_length(v_location) > 500
     or char_length(coalesce(p_notes, '')) > 2000 then
    raise exception 'أحد حقول الزبون أو الملاحظات طويل جداً';
  end if;

  select coalesce(array_agg(id), '{}'::uuid[])
  into v_old_item_ids
  from public.order_items
  where order_id = p_order_id;

  perform public.restore_order_stock(p_order_id);

  for v_item in select * from jsonb_array_elements(p_items) loop
    if jsonb_typeof(v_item) <> 'object' then
      raise exception 'بيانات مادة غير صالحة';
    end if;
    begin
      v_product_id := nullif(v_item ->> 'product_id', '')::uuid;
      v_qty_numeric := (v_item ->> 'quantity')::numeric;
    exception when others then
      raise exception 'معرّف المادة أو الكمية غير صالح';
    end;
    if v_product_id is null or v_qty_numeric is null
       or v_qty_numeric <= 0 or v_qty_numeric > 1000000
       or trunc(v_qty_numeric) <> v_qty_numeric then
      raise exception 'بيانات مادة أو كمية غير صالحة';
    end if;
    v_qty := v_qty_numeric::integer;

    select * into v_product
    from public.products
    where id = v_product_id and store_id = v_store
    limit 1
    for update;
    if not found then
      raise exception 'المادة غير متاحة في هذا المتجر';
    end if;
    -- An inactive product already present on this invoice may be retained;
    -- introducing a different inactive product is not allowed.
    if not v_product.is_active and not exists (
      select 1 from public.order_items
      where order_id = p_order_id and product_id = v_product_id
    ) then
      raise exception 'المادة غير متاحة في هذا المتجر';
    end if;
    if v_product.stock < v_qty then
      raise exception 'المخزون غير كافٍ للمادة: %', v_product.name;
    end if;

    v_subtotal := v_product.price * v_qty;
    insert into public.order_items
      (order_id, product_id, product_name, quantity, unit_price, subtotal, store_id)
    values
      (p_order_id, v_product.id, v_product.name, v_qty,
       v_product.price, v_subtotal, v_store);
    update public.products set stock = stock - v_qty where id = v_product.id;
    v_total := v_total + v_subtotal;
  end loop;

  if coalesce(cardinality(v_old_item_ids), 0) > 0 then
    delete from public.order_items where id = any(v_old_item_ids);
  end if;

  update public.orders
  set customer_id = v_customer_id,
      customer_name = v_name,
      customer_phone = v_phone,
      customer_location = v_location,
      notes = coalesce(p_notes, ''),
      total = v_total
  where id = p_order_id;
  return p_order_id;
end;
$function$;

