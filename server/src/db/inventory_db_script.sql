-- inventory and order platform
-- PostgreSQL schema baseline, organised by backend module.
-- Run once on a fresh database. In production, split each section into node-pg-migrate migrations.
-- Requires PostgreSQL 15+ for FORCE ROW LEVEL SECURITY and gen_random_uuid().

BEGIN;

CREATE EXTENSION IF NOT EXISTS pgcrypto;

-- shared enums
CREATE TYPE user_status AS ENUM ('active', 'locked', 'disabled');
CREATE TYPE membership_status AS ENUM ('invited', 'active', 'suspended');
CREATE TYPE product_status AS ENUM ('active', 'archived');
CREATE TYPE warehouse_status AS ENUM ('active', 'inactive', 'archived');
CREATE TYPE stock_movement_type AS ENUM (
  'receipt', 'adjustment_increase', 'adjustment_decrease',
  'transfer_out', 'transfer_in', 'reservation_release',
  'shipment', 'return'
);
CREATE TYPE transfer_status AS ENUM ('draft', 'requested', 'in_transit', 'received', 'cancelled');
CREATE TYPE order_status AS ENUM ('pending', 'reserved', 'rejected', 'picking', 'packed', 'shipped', 'cancelled', 'expired', 'returned');
CREATE TYPE payment_status AS ENUM ('unpaid', 'paid', 'failed', 'refunded');
CREATE TYPE reservation_status AS ENUM ('active', 'released', 'consumed', 'expired');
CREATE TYPE shipment_status AS ENUM ('pending', 'shipped', 'delivered', 'cancelled');
CREATE TYPE return_status AS ENUM ('requested', 'received', 'completed', 'rejected');
CREATE TYPE import_status AS ENUM ('queued', 'processing', 'completed', 'failed', 'partially_completed');
CREATE TYPE notification_status AS ENUM ('unread', 'read', 'archived');

-- 01. auth
CREATE TABLE users (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  email text NOT NULL,
  password_hash text NOT NULL,
  full_name text NOT NULL,
  status user_status NOT NULL DEFAULT 'active',
  failed_login_attempts integer NOT NULL DEFAULT 0 CHECK (failed_login_attempts >= 0),
  locked_until timestamptz,
  password_changed_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT users_email_lowercase_chk CHECK (email = lower(email)),
  CONSTRAINT users_email_uq UNIQUE (email)
);

CREATE TABLE password_reset_tokens (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  token_hash text NOT NULL UNIQUE,
  expires_at timestamptz NOT NULL,
  used_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX password_reset_tokens_user_idx ON password_reset_tokens(user_id);
CREATE INDEX password_reset_tokens_expiry_idx ON password_reset_tokens(expires_at) WHERE used_at IS NULL;

-- express-session/connect-pg-simple owns its session table; create it using its store/table configuration.

-- 02. organisations and access
CREATE TABLE organizations (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  name text NOT NULL,
  slug text NOT NULL UNIQUE,
  status text NOT NULL DEFAULT 'active' CHECK (status IN ('active', 'suspended', 'closed')),
  created_by uuid REFERENCES users(id) ON DELETE SET NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE permissions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  code text NOT NULL UNIQUE,
  description text NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE roles (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  org_id uuid NOT NULL REFERENCES organizations(id) ON DELETE CASCADE,
  name text NOT NULL,
  is_system boolean NOT NULL DEFAULT false,
  created_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT roles_org_id_id_uq UNIQUE (org_id, id),
  CONSTRAINT roles_org_name_uq UNIQUE (org_id, name)
);

CREATE TABLE role_permissions (
  org_id uuid NOT NULL,
  role_id uuid NOT NULL,
  permission_id uuid NOT NULL REFERENCES permissions(id) ON DELETE RESTRICT,
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (org_id, role_id, permission_id),
  FOREIGN KEY (org_id, role_id) REFERENCES roles(org_id, id) ON DELETE CASCADE
);

CREATE TABLE memberships (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  org_id uuid NOT NULL REFERENCES organizations(id) ON DELETE CASCADE,
  user_id uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  role_id uuid NOT NULL,
  status membership_status NOT NULL DEFAULT 'invited',
  invited_by uuid REFERENCES users(id) ON DELETE SET NULL,
  invited_at timestamptz,
  joined_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT memberships_org_user_uq UNIQUE (org_id, user_id),
  CONSTRAINT memberships_org_id_id_uq UNIQUE (org_id, id),
  FOREIGN KEY (org_id, role_id) REFERENCES roles(org_id, id) ON DELETE RESTRICT
);
CREATE INDEX memberships_user_idx ON memberships(user_id);
CREATE INDEX memberships_org_status_idx ON memberships(org_id, status);

-- 03. audit
CREATE TABLE audit_logs (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  org_id uuid NOT NULL REFERENCES organizations(id) ON DELETE CASCADE,
  actor_user_id uuid REFERENCES users(id) ON DELETE SET NULL,
  action text NOT NULL,
  entity_type text NOT NULL,
  entity_id uuid,
  old_values jsonb,
  new_values jsonb,
  request_id text,
  ip_address inet,
  user_agent text,
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX audit_logs_org_created_idx ON audit_logs(org_id, created_at DESC);
CREATE INDEX audit_logs_entity_idx ON audit_logs(org_id, entity_type, entity_id);

-- 04. catalogue
CREATE TABLE products (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  org_id uuid NOT NULL REFERENCES organizations(id) ON DELETE CASCADE,
  name text NOT NULL,
  description text,
  brand text,
  category text,
  status product_status NOT NULL DEFAULT 'active',
  created_by uuid REFERENCES users(id) ON DELETE SET NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT products_org_id_id_uq UNIQUE (org_id, id)
);
CREATE INDEX products_org_status_name_idx ON products(org_id, status, name);

CREATE TABLE skus (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  org_id uuid NOT NULL,
  product_id uuid NOT NULL,
  sku_code text NOT NULL,
  barcode text,
  name text,
  attributes jsonb NOT NULL DEFAULT '{}'::jsonb,
  reorder_level integer NOT NULL DEFAULT 0 CHECK (reorder_level >= 0),
  status product_status NOT NULL DEFAULT 'active',
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT skus_org_id_id_uq UNIQUE (org_id, id),
  CONSTRAINT skus_org_code_uq UNIQUE (org_id, sku_code),
  FOREIGN KEY (org_id, product_id) REFERENCES products(org_id, id) ON DELETE RESTRICT
);
CREATE UNIQUE INDEX skus_org_barcode_uq ON skus(org_id, barcode) WHERE barcode IS NOT NULL;
CREATE INDEX skus_product_idx ON skus(org_id, product_id);

-- 05. warehouses
CREATE TABLE warehouses (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  org_id uuid NOT NULL REFERENCES organizations(id) ON DELETE CASCADE,
  name text NOT NULL,
  code text NOT NULL,
  address_line1 text,
  address_line2 text,
  city text,
  state text,
  postal_code text,
  country_code char(2),
  status warehouse_status NOT NULL DEFAULT 'active',
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT warehouses_org_id_id_uq UNIQUE (org_id, id),
  CONSTRAINT warehouses_org_name_uq UNIQUE (org_id, name),
  CONSTRAINT warehouses_org_code_uq UNIQUE (org_id, code)
);

-- 06. inventory
CREATE TABLE stock_balances (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  org_id uuid NOT NULL,
  sku_id uuid NOT NULL,
  warehouse_id uuid NOT NULL,
  on_hand integer NOT NULL DEFAULT 0 CHECK (on_hand >= 0),
  reserved integer NOT NULL DEFAULT 0 CHECK (reserved >= 0 AND reserved <= on_hand),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT stock_balances_org_id_id_uq UNIQUE (org_id, id),
  CONSTRAINT stock_balances_sku_warehouse_uq UNIQUE (org_id, sku_id, warehouse_id),
  FOREIGN KEY (org_id, sku_id) REFERENCES skus(org_id, id) ON DELETE RESTRICT,
  FOREIGN KEY (org_id, warehouse_id) REFERENCES warehouses(org_id, id) ON DELETE RESTRICT
);
CREATE INDEX stock_balances_warehouse_idx ON stock_balances(org_id, warehouse_id);

CREATE TABLE stock_movements (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  org_id uuid NOT NULL,
  sku_id uuid NOT NULL,
  warehouse_id uuid NOT NULL,
  movement_type stock_movement_type NOT NULL,
  quantity integer NOT NULL CHECK (quantity > 0),
  reference_type text,
  reference_id uuid,
  reason text,
  actor_user_id uuid REFERENCES users(id) ON DELETE SET NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  FOREIGN KEY (org_id, sku_id) REFERENCES skus(org_id, id) ON DELETE RESTRICT,
  FOREIGN KEY (org_id, warehouse_id) REFERENCES warehouses(org_id, id) ON DELETE RESTRICT
);
CREATE INDEX stock_movements_sku_history_idx ON stock_movements(org_id, sku_id, warehouse_id, created_at DESC);
CREATE INDEX stock_movements_reference_idx ON stock_movements(org_id, reference_type, reference_id);

CREATE TABLE transfers (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  org_id uuid NOT NULL REFERENCES organizations(id) ON DELETE CASCADE,
  transfer_number text NOT NULL,
  from_warehouse_id uuid NOT NULL,
  to_warehouse_id uuid NOT NULL,
  status transfer_status NOT NULL DEFAULT 'draft',
  requested_by uuid REFERENCES users(id) ON DELETE SET NULL,
  received_by uuid REFERENCES users(id) ON DELETE SET NULL,
  requested_at timestamptz,
  shipped_at timestamptz,
  received_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT transfers_org_id_id_uq UNIQUE (org_id, id),
  CONSTRAINT transfers_org_number_uq UNIQUE (org_id, transfer_number),
  CONSTRAINT transfers_different_warehouses_chk CHECK (from_warehouse_id <> to_warehouse_id),
  FOREIGN KEY (org_id, from_warehouse_id) REFERENCES warehouses(org_id, id) ON DELETE RESTRICT,
  FOREIGN KEY (org_id, to_warehouse_id) REFERENCES warehouses(org_id, id) ON DELETE RESTRICT
);

CREATE TABLE transfer_lines (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  org_id uuid NOT NULL,
  transfer_id uuid NOT NULL,
  sku_id uuid NOT NULL,
  quantity integer NOT NULL CHECK (quantity > 0),
  received_quantity integer NOT NULL DEFAULT 0 CHECK (received_quantity >= 0 AND received_quantity <= quantity),
  created_at timestamptz NOT NULL DEFAULT now(),
  FOREIGN KEY (org_id, transfer_id) REFERENCES transfers(org_id, id) ON DELETE CASCADE,
  FOREIGN KEY (org_id, sku_id) REFERENCES skus(org_id, id) ON DELETE RESTRICT,
  CONSTRAINT transfer_lines_transfer_sku_uq UNIQUE (org_id, transfer_id, sku_id)
);

-- 07. channels
CREATE TABLE channels (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  org_id uuid NOT NULL REFERENCES organizations(id) ON DELETE CASCADE,
  name text NOT NULL,
  channel_type text NOT NULL CHECK (channel_type IN ('manual', 'web', 'marketplace', 'mock')),
  webhook_secret_hash text,
  is_active boolean NOT NULL DEFAULT true,
  created_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT channels_org_id_id_uq UNIQUE (org_id, id),
  CONSTRAINT channels_org_name_uq UNIQUE (org_id, name)
);

CREATE TABLE webhook_events (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  org_id uuid NOT NULL,
  channel_id uuid NOT NULL,
  external_event_id text NOT NULL,
  event_type text NOT NULL,
  payload jsonb NOT NULL,
  signature_verified_at timestamptz,
  processing_status text NOT NULL DEFAULT 'received'
    CHECK (processing_status IN ('received', 'processing', 'processed', 'failed', 'ignored')),
  received_at timestamptz NOT NULL DEFAULT now(),
  processed_at timestamptz,
  error_message text,
  FOREIGN KEY (org_id, channel_id) REFERENCES channels(org_id, id) ON DELETE CASCADE,
  CONSTRAINT webhook_events_channel_external_uq UNIQUE (org_id, channel_id, external_event_id)
);
CREATE INDEX webhook_events_status_idx ON webhook_events(org_id, processing_status, received_at);

-- 08. orders
CREATE TABLE orders (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  org_id uuid NOT NULL REFERENCES organizations(id) ON DELETE CASCADE,
  order_number text NOT NULL,
  channel_id uuid,
  customer_name text,
  customer_email text,
  status order_status NOT NULL DEFAULT 'pending',
  payment_status payment_status NOT NULL DEFAULT 'unpaid',
  currency char(3) NOT NULL DEFAULT 'INR',
  subtotal numeric(14,2) NOT NULL DEFAULT 0 CHECK (subtotal >= 0),
  notes text,
  created_by uuid REFERENCES users(id) ON DELETE SET NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT orders_org_id_id_uq UNIQUE (org_id, id),
  CONSTRAINT orders_org_number_uq UNIQUE (org_id, order_number),
  FOREIGN KEY (org_id, channel_id) REFERENCES channels(org_id, id) ON DELETE RESTRICT
);
CREATE INDEX orders_org_created_idx ON orders(org_id, created_at DESC);
CREATE INDEX orders_org_status_idx ON orders(org_id, status, created_at DESC);

CREATE TABLE order_lines (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  org_id uuid NOT NULL,
  order_id uuid NOT NULL,
  sku_id uuid NOT NULL,
  quantity integer NOT NULL CHECK (quantity > 0),
  unit_price numeric(14,2) NOT NULL DEFAULT 0 CHECK (unit_price >= 0),
  line_total numeric(14,2) GENERATED ALWAYS AS (quantity * unit_price) STORED,
  created_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT order_lines_org_id_id_uq UNIQUE (org_id, id),
  CONSTRAINT order_lines_order_sku_uq UNIQUE (org_id, order_id, sku_id),
  FOREIGN KEY (org_id, order_id) REFERENCES orders(org_id, id) ON DELETE CASCADE,
  FOREIGN KEY (org_id, sku_id) REFERENCES skus(org_id, id) ON DELETE RESTRICT
);
CREATE INDEX order_lines_sku_idx ON order_lines(org_id, sku_id);

CREATE TABLE reservations (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  org_id uuid NOT NULL,
  order_line_id uuid NOT NULL,
  warehouse_id uuid NOT NULL,
  quantity integer NOT NULL CHECK (quantity > 0),
  status reservation_status NOT NULL DEFAULT 'active',
  expires_at timestamptz,
  released_at timestamptz,
  consumed_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  FOREIGN KEY (org_id, order_line_id) REFERENCES order_lines(org_id, id) ON DELETE RESTRICT,
  FOREIGN KEY (org_id, warehouse_id) REFERENCES warehouses(org_id, id) ON DELETE RESTRICT
);
CREATE UNIQUE INDEX reservations_one_active_per_line_uq
  ON reservations(org_id, order_line_id) WHERE status = 'active';
CREATE INDEX reservations_expiry_idx ON reservations(expires_at) WHERE status = 'active';

CREATE TABLE shipments (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  org_id uuid NOT NULL,
  order_id uuid NOT NULL,
  shipment_number text NOT NULL,
  status shipment_status NOT NULL DEFAULT 'pending',
  carrier_name text,
  tracking_ref text,
  shipped_at timestamptz,
  delivered_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT shipments_org_id_id_uq UNIQUE (org_id, id),
  CONSTRAINT shipments_one_per_order_uq UNIQUE (org_id, order_id),
  CONSTRAINT shipments_org_number_uq UNIQUE (org_id, shipment_number),
  FOREIGN KEY (org_id, order_id) REFERENCES orders(org_id, id) ON DELETE RESTRICT
);

CREATE TABLE returns (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  org_id uuid NOT NULL,
  order_id uuid NOT NULL,
  status return_status NOT NULL DEFAULT 'requested',
  reason text NOT NULL,
  requested_by uuid REFERENCES users(id) ON DELETE SET NULL,
  received_by uuid REFERENCES users(id) ON DELETE SET NULL,
  requested_at timestamptz NOT NULL DEFAULT now(),
  completed_at timestamptz,
  CONSTRAINT returns_one_per_order_uq UNIQUE (org_id, order_id),
  FOREIGN KEY (org_id, order_id) REFERENCES orders(org_id, id) ON DELETE RESTRICT
);

-- 09. idempotency
CREATE TABLE idempotency_keys (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  org_id uuid NOT NULL REFERENCES organizations(id) ON DELETE CASCADE,
  idempotency_key text NOT NULL,
  request_hash text NOT NULL,
  response_status integer,
  response_body jsonb,
  resource_type text,
  resource_id uuid,
  created_at timestamptz NOT NULL DEFAULT now(),
  expires_at timestamptz NOT NULL DEFAULT (now() + interval '24 hours'),
  CONSTRAINT idempotency_org_key_uq UNIQUE (org_id, idempotency_key)
);
CREATE INDEX idempotency_expiry_idx ON idempotency_keys(expires_at);

-- 10. imports
CREATE TABLE imports (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  org_id uuid NOT NULL REFERENCES organizations(id) ON DELETE CASCADE,
  import_type text NOT NULL CHECK (import_type IN ('products', 'skus')),
  status import_status NOT NULL DEFAULT 'queued',
  original_filename text NOT NULL,
  storage_key text,
  total_rows integer NOT NULL DEFAULT 0 CHECK (total_rows >= 0),
  processed_rows integer NOT NULL DEFAULT 0 CHECK (processed_rows >= 0),
  successful_rows integer NOT NULL DEFAULT 0 CHECK (successful_rows >= 0),
  failed_rows integer NOT NULL DEFAULT 0 CHECK (failed_rows >= 0),
  error_report jsonb NOT NULL DEFAULT '[]'::jsonb,
  created_by uuid REFERENCES users(id) ON DELETE SET NULL,
  started_at timestamptz,
  completed_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX imports_org_created_idx ON imports(org_id, created_at DESC);

-- 11. notifications
CREATE TABLE notifications (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  org_id uuid NOT NULL REFERENCES organizations(id) ON DELETE CASCADE,
  user_id uuid REFERENCES users(id) ON DELETE CASCADE,
  notification_type text NOT NULL,
  title text NOT NULL,
  message text NOT NULL,
  payload jsonb NOT NULL DEFAULT '{}'::jsonb,
  status notification_status NOT NULL DEFAULT 'unread',
  dedupe_key text,
  created_at timestamptz NOT NULL DEFAULT now(),
  read_at timestamptz,
  CONSTRAINT notifications_org_id_id_uq UNIQUE (org_id, id)
);
CREATE UNIQUE INDEX notifications_dedupe_uq
  ON notifications(org_id, dedupe_key) WHERE dedupe_key IS NOT NULL;
CREATE INDEX notifications_user_unread_idx
  ON notifications(org_id, user_id, created_at DESC) WHERE status = 'unread';

-- 12. reporting summaries
CREATE TABLE daily_order_summaries (
  org_id uuid NOT NULL REFERENCES organizations(id) ON DELETE CASCADE,
  summary_date date NOT NULL,
  channel_id uuid,
  orders_count integer NOT NULL DEFAULT 0 CHECK (orders_count >= 0),
  shipped_count integer NOT NULL DEFAULT 0 CHECK (shipped_count >= 0),
  rejected_count integer NOT NULL DEFAULT 0 CHECK (rejected_count >= 0),
  gross_value numeric(16,2) NOT NULL DEFAULT 0 CHECK (gross_value >= 0),
  refreshed_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (org_id, summary_date, channel_id),
  FOREIGN KEY (org_id, channel_id) REFERENCES channels(org_id, id) ON DELETE CASCADE
);

CREATE TABLE daily_stock_summaries (
  org_id uuid NOT NULL REFERENCES organizations(id) ON DELETE CASCADE,
  summary_date date NOT NULL,
  sku_id uuid NOT NULL,
  warehouse_id uuid NOT NULL,
  on_hand integer NOT NULL CHECK (on_hand >= 0),
  reserved integer NOT NULL CHECK (reserved >= 0 AND reserved <= on_hand),
  refreshed_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (org_id, summary_date, sku_id, warehouse_id),
  FOREIGN KEY (org_id, sku_id) REFERENCES skus(org_id, id) ON DELETE CASCADE,
  FOREIGN KEY (org_id, warehouse_id) REFERENCES warehouses(org_id, id) ON DELETE CASCADE
);

-- 13. outbox for reliable post-transaction work
CREATE TABLE outbox_events (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  org_id uuid NOT NULL REFERENCES organizations(id) ON DELETE CASCADE,
  aggregate_type text NOT NULL,
  aggregate_id uuid NOT NULL,
  event_type text NOT NULL,
  payload jsonb NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  published_at timestamptz,
  attempts integer NOT NULL DEFAULT 0 CHECK (attempts >= 0),
  last_error text
);
CREATE INDEX outbox_unpublished_idx ON outbox_events(created_at) WHERE published_at IS NULL;

-- tenant-safe composite indexes and RLS policies.
-- Set app.org_id inside every tenant-scoped transaction using:
-- SELECT set_config('app.org_id', '<uuid>', true);
DO $$
DECLARE
  t text;
BEGIN
  FOREACH t IN ARRAY ARRAY[
    'roles','role_permissions','memberships','audit_logs','products','skus',
    'warehouses','stock_balances','stock_movements','transfers','transfer_lines',
    'channels','webhook_events','orders','order_lines','reservations','shipments',
    'returns','idempotency_keys','imports','notifications','daily_order_summaries',
    'daily_stock_summaries','outbox_events'
  ]
  LOOP
    EXECUTE format('ALTER TABLE %I ENABLE ROW LEVEL SECURITY', t);
    EXECUTE format('ALTER TABLE %I FORCE ROW LEVEL SECURITY', t);
    EXECUTE format(
      'CREATE POLICY tenant_isolation_%I ON %I USING (org_id = nullif(current_setting(''app.org_id'', true), '''')::uuid) WITH CHECK (org_id = nullif(current_setting(''app.org_id'', true), '''')::uuid)',
      t, t
    );
  END LOOP;
END $$;

-- users, organizations and permissions are global lookup/auth tables.
-- Restrict their access through application services and database grants.
-- Do not grant the runtime role ownership, BYPASSRLS, or unrestricted DDL.
COMMIT;

-- IMPORTANT IMPLEMENTATION NOTES:
-- 1. Create a non-owner runtime DB role and grant only required table/sequence/function privileges.
-- 2. Seed permissions and per-organisation roles in a separate seed migration.
-- 3. Add a deferred constraint trigger or transactional service rule to ensure each active organisation
--    always has at least one active owner; a simple CHECK cannot enforce a cross-row rule.
-- 4. Keep stock_balances updates and stock_movements inserts in the same transaction.
-- 5. For order reservation, atomically update stock_balances only when on_hand - reserved >= requested quantity.
-- 6. Make stock_movements and audit_logs append-only by denying UPDATE/DELETE to the runtime role
--    and/or adding database triggers.
-- 7. The partial unique index on reservations enforces one active reservation per order line.
-- 8. If daily_order_summaries needs a "no channel" bucket, replace nullable channel_id in its PK
--    with a non-null sentinel strategy or use a separate summary key.
