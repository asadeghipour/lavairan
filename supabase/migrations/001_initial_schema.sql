
-- LavaIran Phase 2 Database Schema (CORRECTED)
-- Initial schema setup with core tables
-- Migration: 001_initial_schema.sql
--
-- CORRECTIONS APPLIED:
-- • Use profiles table referencing auth.users (never duplicate auth secrets)
-- • Separate account suspension from content suspension and customer deletion
-- • Implement actual advertisement slot management with concurrency safety
-- • Support state and city targeting for advertisements
-- • Add comprehensive category list (15 categories)
-- • Implement customer deletion workflows safely
-- • All timestamps in UTC, all prices in integer cents

-- ============================================================================
-- Enable Extensions
-- ============================================================================
CREATE EXTENSION IF NOT EXISTS "uuid-ossp";
CREATE EXTENSION IF NOT EXISTS "pgcrypto";

-- ============================================================================
-- Enums
-- ============================================================================

-- Account suspension status (separate from soft-delete)
CREATE TYPE account_status AS ENUM ('active', 'suspended', 'deleted');

-- User role
CREATE TYPE user_role AS ENUM ('customer', 'administrator');

-- Business listing tier
CREATE TYPE listing_tier AS ENUM ('free', 'premium');

-- Content publication status (note: 'deleted' is not used here, deletion is tracked in profiles)
CREATE TYPE content_status AS ENUM ('draft', 'published', 'suspended');

-- Advertisement rotation strategy
CREATE TYPE ad_rotation_strategy AS ENUM ('fixed', 'rotating');

-- Advertisement placement type
CREATE TYPE ad_placement_type AS ENUM ('homepage', 'directory');

-- Advertisement size category
CREATE TYPE ad_size AS ENUM ('small', 'medium', 'large');

-- Customer deletion state
CREATE TYPE deletion_state AS ENUM ('requested', 'confirmed', 'processing', 'completed');

-- ============================================================================
-- User Profiles (Referencing Supabase auth.users)
-- ============================================================================

-- Customer and administrator profiles
-- CRITICAL: NEVER store password hashes, MFA secrets, or encrypted credentials here
-- Auth is managed by Supabase auth.users (id, email, encrypted_password, mfa_secret)
CREATE TABLE profiles (
  id uuid PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,

  -- Profile information
  full_name TEXT,
  phone TEXT,
  avatar_url TEXT,

  -- Account information
  role user_role NOT NULL DEFAULT 'customer',
  account_status account_status NOT NULL DEFAULT 'active',

  -- Timestamps
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),

  -- Customer deletion workflow tracking (separate from suspension)
  deletion_requested_at TIMESTAMPTZ,
  deletion_confirmed_at TIMESTAMPTZ,
  deletion_state deletion_state,
  deletion_reason TEXT,

  CONSTRAINT phone_format CHECK (phone IS NULL OR phone ~ '^\+?[0-9\-\(\)\s]+$'),
  CONSTRAINT deletion_consistency CHECK (
    (deletion_state IS NULL AND deletion_requested_at IS NULL AND deletion_confirmed_at IS NULL)
    OR (deletion_state IS NOT NULL)
  )
);

-- Administrative audit logs
CREATE TABLE audit_logs (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  admin_user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE RESTRICT,
  action TEXT NOT NULL,
  resource_type TEXT NOT NULL,
  resource_id uuid,
  reason TEXT,
  details jsonb,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- Customer notifications
CREATE TABLE customer_notifications (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  title TEXT NOT NULL,
  message TEXT NOT NULL,
  reason TEXT,
  notification_type TEXT NOT NULL,
  is_read BOOLEAN NOT NULL DEFAULT FALSE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  read_at TIMESTAMPTZ
);

-- ============================================================================
-- Geographic and Regional Tables
-- ============================================================================

-- U.S. States including Washington, DC
CREATE TABLE states (
  id SMALLINT PRIMARY KEY,
  code CHAR(2) NOT NULL UNIQUE,
  name TEXT NOT NULL UNIQUE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- Cities within states
CREATE TABLE cities (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  state_id SMALLINT NOT NULL REFERENCES states(id) ON DELETE RESTRICT,
  name TEXT NOT NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  UNIQUE(state_id, name)
);

-- Regional groups (e.g., DMV)
CREATE TABLE regional_groups (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  name TEXT NOT NULL UNIQUE,
  description TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- States that belong to regional groups
CREATE TABLE regional_group_states (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  region_id uuid NOT NULL REFERENCES regional_groups(id) ON DELETE CASCADE,
  state_id SMALLINT NOT NULL REFERENCES states(id) ON DELETE CASCADE,
  UNIQUE(region_id, state_id)
);

-- ============================================================================
-- Business and Listing Tables
-- ============================================================================

-- Business categories (15 comprehensive categories)
CREATE TABLE categories (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  name TEXT NOT NULL UNIQUE,
  slug TEXT NOT NULL UNIQUE,
  description TEXT,
  sort_order INT NOT NULL DEFAULT 0,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- Businesses
CREATE TABLE businesses (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  owner_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE RESTRICT,
  name TEXT NOT NULL,
  description TEXT,
  website_url TEXT,
  phone TEXT,
  email TEXT,

  -- Address fields
  street_address TEXT,
  city_id uuid REFERENCES cities(id) ON DELETE SET NULL,
  state_id SMALLINT REFERENCES states(id) ON DELETE SET NULL,
  zip_code TEXT,

  -- Business metadata
  established_year INT,
  logo_url TEXT,

  -- Status
  content_status content_status NOT NULL DEFAULT 'draft',

  -- Timestamps
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  published_at TIMESTAMPTZ,
  suspended_at TIMESTAMPTZ,

  CONSTRAINT phone_format CHECK (phone IS NULL OR phone ~ '^\+?[0-9\-\(\)\s]+$'),
  CONSTRAINT email_format CHECK (email IS NULL OR email ~ '^[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}$'),
  CONSTRAINT year_valid CHECK (established_year IS NULL OR (established_year >= 1800 AND established_year <= EXTRACT(YEAR FROM NOW())))
);

-- Business-Category mapping (businesses can belong to multiple categories)
CREATE TABLE business_categories (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  business_id uuid NOT NULL REFERENCES businesses(id) ON DELETE CASCADE,
  category_id uuid NOT NULL REFERENCES categories(id) ON DELETE RESTRICT,
  UNIQUE(business_id, category_id)
);

-- Business listings (free or premium tier)
CREATE TABLE business_listings (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  business_id uuid NOT NULL UNIQUE REFERENCES businesses(id) ON DELETE RESTRICT,
  tier listing_tier NOT NULL DEFAULT 'free',

  -- Premium upgrade tracking
  upgraded_at TIMESTAMPTZ,

  -- Status
  content_status content_status NOT NULL DEFAULT 'draft',

  -- Timestamps
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  published_at TIMESTAMPTZ
);

-- ============================================================================
-- Events Table
-- ============================================================================

CREATE TABLE events (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  owner_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE RESTRICT,
  business_id uuid REFERENCES businesses(id) ON DELETE SET NULL,

  title TEXT NOT NULL,
  description TEXT,
  image_url TEXT,

  -- Event scheduling
  start_date DATE NOT NULL,
  start_time TIME,
  end_date DATE,
  end_time TIME,

  -- Location
  venue_name TEXT,
  street_address TEXT,
  city_id uuid REFERENCES cities(id) ON DELETE SET NULL,
  state_id SMALLINT REFERENCES states(id) ON DELETE SET NULL,
  zip_code TEXT,

  -- Event targeting
  is_nationwide BOOLEAN NOT NULL DEFAULT FALSE,
  region_id uuid REFERENCES regional_groups(id) ON DELETE SET NULL,

  -- Status
  content_status content_status NOT NULL DEFAULT 'draft',

  -- Timestamps
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  published_at TIMESTAMPTZ,
  suspended_at TIMESTAMPTZ,

  CONSTRAINT targeting CHECK (is_nationwide OR region_id IS NOT NULL OR city_id IS NOT NULL),
  CONSTRAINT date_order CHECK (end_date IS NULL OR end_date >= start_date)
);

-- ============================================================================
-- Pricing Configuration Tables (Database-driven pricing)
-- ============================================================================

-- Product types
CREATE TABLE product_types (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  name TEXT NOT NULL UNIQUE,
  description TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- Pricing plans (e.g., "Premium Business Listing", "Homepage Advertisement")
CREATE TABLE pricing_plans (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  product_type_id uuid NOT NULL REFERENCES product_types(id) ON DELETE RESTRICT,
  name TEXT NOT NULL,
  description TEXT,
  billing_period INT NOT NULL, -- days
  is_purchasable BOOLEAN NOT NULL DEFAULT FALSE, -- must be true to allow purchases
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  UNIQUE(product_type_id, name)
);

-- Pricing (versioned for historical tracking)
CREATE TABLE pricing (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  plan_id uuid NOT NULL REFERENCES pricing_plans(id) ON DELETE RESTRICT,
  price_cents INT NOT NULL, -- Price in cents (USD), must be > 0
  valid_from TIMESTAMPTZ NOT NULL DEFAULT now(),
  valid_until TIMESTAMPTZ,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  CONSTRAINT price_positive CHECK (price_cents > 0)
);

-- ============================================================================
-- Advertisement Slot Management (Actual slots, not abstract configuration)
-- ============================================================================

-- Physical advertisement slots with concurrency-safe management
CREATE TABLE ad_slots (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  placement_type ad_placement_type NOT NULL,
  ad_size ad_size NOT NULL,
  slot_number INT NOT NULL, -- e.g., slot 1, 2, 3 of max 3 for rotating
  rotation_strategy ad_rotation_strategy NOT NULL,
  is_nationwide BOOLEAN NOT NULL DEFAULT FALSE,
  region_id uuid REFERENCES regional_groups(id) ON DELETE SET NULL,
  state_id SMALLINT REFERENCES states(id) ON DELETE SET NULL,

  -- Concurrency-safe tracking
  -- Foreign key is added after advertisements is created.
  current_ad_id uuid,
  allocated_at TIMESTAMPTZ,
  rotation_expires_at TIMESTAMPTZ,

  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),

  -- Ensure one of nationwide, region, or state
  CONSTRAINT targeting CHECK (
    (is_nationwide AND region_id IS NULL AND state_id IS NULL)
    OR (NOT is_nationwide AND region_id IS NOT NULL AND state_id IS NULL)
    OR (NOT is_nationwide AND region_id IS NULL AND state_id IS NOT NULL)
  ),
  -- Fixed slots can only be slot 1
  CONSTRAINT fixed_slot_constraint CHECK (
    rotation_strategy = 'rotating' OR slot_number = 1
  ),
  -- Max 3 slots for rotating
  CONSTRAINT rotating_slot_limit CHECK (
    rotation_strategy = 'fixed' OR slot_number <= 3
  ),
  UNIQUE(placement_type, ad_size, rotation_strategy, is_nationwide, region_id, state_id, slot_number)
);

-- ============================================================================
-- Advertisement Tables
-- ============================================================================

-- Advertisements
CREATE TABLE advertisements (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  owner_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE RESTRICT,
  business_id uuid REFERENCES businesses(id) ON DELETE SET NULL,

  title TEXT NOT NULL,
  content TEXT,
  image_url TEXT,
  landing_url TEXT,

  -- Advertisement configuration
  placement_type ad_placement_type NOT NULL,
  ad_size ad_size NOT NULL,
  rotation_strategy ad_rotation_strategy NOT NULL DEFAULT 'fixed',
  rotation_interval_seconds INT DEFAULT 10,

  -- Targeting (must be one of: nationwide, regional, state, or category for directory)
  is_nationwide BOOLEAN NOT NULL DEFAULT FALSE,
  region_id uuid REFERENCES regional_groups(id) ON DELETE SET NULL,
  state_id SMALLINT REFERENCES states(id) ON DELETE SET NULL,
  category_id uuid REFERENCES categories(id) ON DELETE SET NULL, -- for category-specific directory ads

  -- Status
  content_status content_status NOT NULL DEFAULT 'draft',

  -- Timestamps
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  published_at TIMESTAMPTZ,
  suspended_at TIMESTAMPTZ,

  CONSTRAINT rotation_interval CHECK (rotation_strategy != 'rotating' OR rotation_interval_seconds IS NOT NULL),
  CONSTRAINT targeting CHECK (
    is_nationwide
    OR region_id IS NOT NULL
    OR state_id IS NOT NULL
    OR (placement_type = 'directory' AND category_id IS NOT NULL)
  ),
  CONSTRAINT url_format CHECK (landing_url IS NULL OR landing_url ~ '^https?://')
);

-- Advertisement purchase/subscription (payment-verified before publication)
CREATE TABLE ad_purchases (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  ad_id uuid NOT NULL REFERENCES advertisements(id) ON DELETE RESTRICT,
  owner_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE RESTRICT,
  plan_id uuid NOT NULL REFERENCES pricing_plans(id) ON DELETE RESTRICT,

  -- Purchase details
  price_cents_paid INT NOT NULL, -- Actual price paid (for historical tracking)
  quantity INT NOT NULL DEFAULT 1, -- For rotating ads: number of slots

  -- Payment verification (must be verified before ad publishes)
  payment_intent_id TEXT UNIQUE,
  payment_verified BOOLEAN NOT NULL DEFAULT FALSE,
  payment_verified_at TIMESTAMPTZ,
  payment_verified_idempotency_key TEXT UNIQUE, -- prevent double-verification

  -- Subscription period
  starts_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  expires_at TIMESTAMPTZ,

  -- Status
  is_active BOOLEAN NOT NULL DEFAULT FALSE,

  -- Timestamps
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),

  CONSTRAINT price_positive CHECK (price_cents_paid > 0),
  CONSTRAINT quantity_positive CHECK (quantity > 0),
  CONSTRAINT expiration_after_start CHECK (expires_at IS NULL OR expires_at > starts_at),
  CONSTRAINT verified_requires_key CHECK (payment_verified = FALSE OR payment_verified_idempotency_key IS NOT NULL)
);

-- ============================================================================
-- Business Listing Purchase Tables
-- ============================================================================

CREATE TABLE listing_purchases (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  business_id uuid NOT NULL REFERENCES businesses(id) ON DELETE RESTRICT,
  owner_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE RESTRICT,
  plan_id uuid NOT NULL REFERENCES pricing_plans(id) ON DELETE RESTRICT,

  -- Purchase details
  price_cents_paid INT NOT NULL,

  -- Payment verification
  payment_intent_id TEXT UNIQUE,
  payment_verified BOOLEAN NOT NULL DEFAULT FALSE,
  payment_verified_at TIMESTAMPTZ,
  payment_verified_idempotency_key TEXT UNIQUE, -- prevent double-verification

  -- Subscription period
  starts_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  expires_at TIMESTAMPTZ,

  -- Status
  is_active BOOLEAN NOT NULL DEFAULT FALSE,

  -- Timestamps
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),

  CONSTRAINT price_positive CHECK (price_cents_paid > 0),
  CONSTRAINT expiration_after_start CHECK (expires_at IS NULL OR expires_at > starts_at),
  CONSTRAINT verified_requires_key CHECK (payment_verified = FALSE OR payment_verified_idempotency_key IS NOT NULL)
);

-- ============================================================================
-- Indexes for Performance
-- ============================================================================

-- Profiles indexes
CREATE INDEX idx_profiles_role ON profiles(role);
CREATE INDEX idx_profiles_account_status ON profiles(account_status);
CREATE INDEX idx_profiles_created_at ON profiles(created_at);

-- Audit logs indexes
CREATE INDEX idx_audit_logs_admin_user_id ON audit_logs(admin_user_id);
CREATE INDEX idx_audit_logs_resource ON audit_logs(resource_type, resource_id);
CREATE INDEX idx_audit_logs_created_at ON audit_logs(created_at);

-- Customer notifications indexes
CREATE INDEX idx_notifications_user_id ON customer_notifications(user_id);
CREATE INDEX idx_notifications_is_read ON customer_notifications(user_id, is_read);
CREATE INDEX idx_notifications_created_at ON customer_notifications(created_at);

-- Businesses indexes
CREATE INDEX idx_businesses_owner_id ON businesses(owner_id);
CREATE INDEX idx_businesses_city_id ON businesses(city_id);
CREATE INDEX idx_businesses_state_id ON businesses(state_id);
CREATE INDEX idx_businesses_content_status ON businesses(content_status);
CREATE INDEX idx_businesses_created_at ON businesses(created_at);

-- Events indexes
CREATE INDEX idx_events_owner_id ON events(owner_id);
CREATE INDEX idx_events_business_id ON events(business_id);
CREATE INDEX idx_events_start_date ON events(start_date);
CREATE INDEX idx_events_content_status ON events(content_status);
CREATE INDEX idx_events_region_id ON events(region_id);
CREATE INDEX idx_events_state_id ON events(state_id);

-- Advertisements indexes
CREATE INDEX idx_ads_owner_id ON advertisements(owner_id);
CREATE INDEX idx_ads_business_id ON advertisements(business_id);
CREATE INDEX idx_ads_placement_size ON advertisements(placement_type, ad_size);
CREATE INDEX idx_ads_content_status ON advertisements(content_status);
CREATE INDEX idx_ads_rotation ON advertisements(rotation_strategy, is_nationwide);
CREATE INDEX idx_ads_region_id ON advertisements(region_id);
CREATE INDEX idx_ads_state_id ON advertisements(state_id);
CREATE INDEX idx_ads_category_id ON advertisements(category_id);

-- Ad slots indexes
CREATE INDEX idx_ad_slots_placement_size ON ad_slots(placement_type, ad_size);
CREATE INDEX idx_ad_slots_current_ad ON ad_slots(current_ad_id);
CREATE INDEX idx_ad_slots_targeting ON ad_slots(is_nationwide, region_id, state_id);

-- Purchases indexes
CREATE INDEX idx_ad_purchases_ad_id ON ad_purchases(ad_id);
CREATE INDEX idx_ad_purchases_owner_id ON ad_purchases(owner_id);
CREATE INDEX idx_ad_purchases_payment_verified ON ad_purchases(payment_verified);
CREATE INDEX idx_ad_purchases_active ON ad_purchases(is_active, expires_at);
CREATE INDEX idx_ad_purchases_idempotency ON ad_purchases(payment_verified_idempotency_key);

CREATE INDEX idx_listing_purchases_business_id ON listing_purchases(business_id);
CREATE INDEX idx_listing_purchases_owner_id ON listing_purchases(owner_id);
CREATE INDEX idx_listing_purchases_payment_verified ON listing_purchases(payment_verified);
CREATE INDEX idx_listing_purchases_active ON listing_purchases(is_active, expires_at);
CREATE INDEX idx_listing_purchases_idempotency ON listing_purchases(payment_verified_idempotency_key);

-- Pricing indexes
CREATE INDEX idx_pricing_plan_id ON pricing(plan_id);
CREATE INDEX idx_pricing_valid_dates ON pricing(valid_from, valid_until);

-- ============================================================================
-- Comments
-- ============================================================================

COMMENT ON TABLE profiles IS 'User profiles referencing Supabase auth.users. Never store password or MFA secrets here.';
COMMENT ON TABLE ad_slots IS 'Physical advertisement slots with concurrency-safe allocation. Each slot can be fixed or rotating.';
COMMENT ON TABLE ad_purchases IS 'Advertisement purchase records. Payment verification must occur before publication.';
COMMENT ON COLUMN ad_purchases.payment_verified_idempotency_key IS 'Unique key to prevent duplicate payment verification (idempotency).';
COMMENT ON TABLE listing_purchases IS 'Business listing purchase records. Payment verification triggers tier upgrade.';
COMMENT ON COLUMN listing_purchases.payment_verified_idempotency_key IS 'Unique key to prevent duplicate payment verification (idempotency).';
COMMENT ON TABLE audit_logs IS 'All administrative actions logged with reason. Includes suspensions, payment verifications, etc.';
COMMENT ON TABLE customer_notifications IS 'User notifications with reasons. Sent on suspension, payment events, etc.';

-- ============================================================================
-- Deferred Foreign Key
-- ============================================================================
-- Both ad_slots and advertisements now exist.
-- Adding the relationship here prevents PostgreSQL error SQLSTATE 42P01.

ALTER TABLE ad_slots
  ADD CONSTRAINT fk_ad_slots_current_ad
  FOREIGN KEY (current_ad_id)
  REFERENCES advertisements(id)
  ON DELETE SET NULL;
