# POS PRO — Database schema plan

All primary keys are UUID text. Monetary values use integer minor units (paisa). Foreign keys are enabled. Posted financial records are retained; correction records reference originals.

## Organization and access
- businesses(id, name, logo_path, address, phone, currency_code, locale, created_at)
- branches(id, business_id, name, code, address, is_active)
- app_settings(id, branch_id, setting_key, setting_value, updated_at)
- users(id, branch_id, display_name, pin_hash, password_hash, is_active, created_at)
- roles(id, name)
- permissions(id, code, description)
- user_roles(user_id, role_id)
- role_permissions(role_id, permission_id)
- audit_logs(id, branch_id, actor_id, action, entity_type, entity_id, reason, created_at)

## Menu
- categories(id, branch_id, name, sort_order, is_active)
- menu_items(id, branch_id, category_id, name, description, image_path, is_available)
- item_variants(id, item_id, name, price_minor, is_active)
- modifier_groups(id, item_id, name, min_select, max_select)
- modifiers(id, group_id, name, price_delta_minor)
- item_prices(id, item_id, channel, price_minor, effective_from)

## Service and orders
- halls(id, branch_id, name, sort_order)
- dining_tables(id, hall_id, name, capacity, shape, x, y, width, height, rotation, status)
- order_takers(id, branch_id, user_id, display_name, is_active)
- customers(id, branch_id, name, phone, notes, loyalty_points)
- orders(id, branch_id, order_no, order_type, table_id, customer_id, order_taker_id, status, opened_at, updated_at)
- order_items(id, order_id, menu_item_id, item_name_snapshot, variant_name_snapshot, qty_milli, unit_price_minor, discount_minor, tax_minor, notes, status, added_at, added_by)
- order_item_modifiers(id, order_item_id, modifier_name_snapshot, price_delta_minor)
- kot_tickets(id, order_id, ticket_no, department_id, status, created_at, sent_at)
- kot_items(id, kot_ticket_id, order_item_id, qty_milli, status, notes)
- kitchen_departments(id, branch_id, name, printer_profile_id)

## Billing and payments
- bills(id, branch_id, order_id, bill_no, subtotal_minor, discount_minor, tax_minor, service_charge_minor, total_minor, status, created_at, posted_at)
- bill_items(id, bill_id, order_item_id, item_name_snapshot, qty_milli, unit_price_minor, line_total_minor)
- payments(id, bill_id, shift_id, method, amount_minor, reference, status, received_at)
- refunds(id, bill_id, payment_id, shift_id, amount_minor, reason, approved_by, created_at)
- bill_adjustments(id, bill_id, type, amount_minor, reason, approved_by, created_at)

## Cash control
- cash_drawers(id, branch_id, name, is_active)
- shifts(id, drawer_id, cashier_id, opened_at, opening_cash_minor, closed_at, expected_cash_minor, counted_cash_minor, difference_minor, status, close_reason, approved_by)
- cash_transactions(id, drawer_id, shift_id, type, amount_minor, payment_method, reference_type, reference_id, reason, actor_id, created_at)
- expense_categories(id, branch_id, name)
- expenses(id, branch_id, shift_id, category_id, amount_minor, payment_method, description, receipt_path, actor_id, created_at)

Expected close = opening cash + cash sales + cash received - cash refunds - cash expenses - cash paid out - cash deposits. Difference = counted cash - expected close.

## Inventory and customer engagement
- ingredients(id, branch_id, name, unit, reorder_level_milli, current_stock_milli)
- recipes(id, menu_item_id, version, is_active)
- recipe_lines(id, recipe_id, ingredient_id, quantity_milli)
- stock_movements(id, ingredient_id, movement_type, quantity_milli, unit_cost_minor, reference_type, reference_id, actor_id, created_at)
- suppliers(id, branch_id, name, phone, notes)
- purchase_orders(id, branch_id, supplier_id, status, total_minor, created_at)
- purchase_lines(id, purchase_order_id, ingredient_id, quantity_milli, unit_cost_minor)
- loyalty_transactions(id, customer_id, bill_id, points_delta, reason, created_at)

## Devices, sync and backup
- devices(id, branch_id, device_name, device_role, last_seen_at)
- sync_outbox(id, device_id, event_uuid, aggregate_type, aggregate_id, payload_json, created_at, synced_at, retry_count)
- sync_inbox(id, event_uuid, source_device_id, received_at, result)
- sync_conflicts(id, event_uuid, aggregate_type, aggregate_id, local_payload, remote_payload, status, resolved_at)
- backup_history(id, file_path, schema_version, created_at, checksum, status)

## Rules
- Unique indexes: (branch_id, order_no), (branch_id, bill_no), (department_id, ticket_no), event_uuid.
- Foreign keys use RESTRICT for posted financial records; CASCADE only for safe dependent draft/configuration data.
- Quantities use thousandths (qty_milli) to support weight-based menu items.
- Item and price snapshots preserve historical receipts if menu prices change.
