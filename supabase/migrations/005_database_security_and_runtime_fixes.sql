-- LavaIran Phase 2: corrections verified as necessary by local test run.
-- Applies AFTER 001 through 004. No production deployment until re-tested.
-- Does not create prices, payment transactions, or advertisement inventory.
BEGIN;

-- Non-admin/system audit events cannot honestly have an administrator ID.
ALTER TABLE public.audit_logs ALTER COLUMN admin_user_id DROP NOT NULL;
ALTER TABLE public.audit_logs ADD COLUMN actor_user_id uuid;
COMMENT ON COLUMN public.audit_logs.actor_user_id IS
  'Authenticated actor, when present; admin_user_id remains the administrator for admin actions.';

-- A normal UNIQUE constraint permits repeated NULLs, including nationwide slots.
ALTER TABLE public.ad_slots ADD CONSTRAINT ad_slots_positive_number CHECK (slot_number >= 1);
CREATE UNIQUE INDEX ad_slots_unique_scope_number
  ON public.ad_slots (placement_type, ad_size, rotation_strategy, is_nationwide, region_id, state_id, slot_number)
  NULLS NOT DISTINCT;

-- Keep RLS helper functions outside the public API schema. SECURITY DEFINER
-- helpers read only the minimum needed and avoid re-entering protected policies.
CREATE SCHEMA lavairan_private;
REVOKE ALL ON SCHEMA lavairan_private FROM PUBLIC;
GRANT USAGE ON SCHEMA lavairan_private TO anon, authenticated, service_role;

CREATE OR REPLACE FUNCTION public.get_current_admin()
RETURNS uuid LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = '' SET row_security = off AS $$
  SELECT p.id FROM public.profiles p
  WHERE p.id=auth.uid() AND p.role='administrator'
    AND p.account_status='active'
    AND p.deletion_state IS DISTINCT FROM 'completed'
    AND COALESCE(auth.jwt()->>'aal','')='aal2'
$$;

CREATE FUNCTION lavairan_private.is_admin()
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = '' SET row_security = off AS $$
  SELECT public.get_current_admin() IS NOT NULL
$$;

CREATE FUNCTION lavairan_private.profile_active(p_id uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = '' SET row_security = off AS $$
  SELECT EXISTS(SELECT 1 FROM public.profiles p WHERE p.id=p_id
    AND p.account_status='active' AND p.deletion_state IS DISTINCT FROM 'completed')
$$;

CREATE FUNCTION lavairan_private.active_customer()
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = '' SET row_security = off AS $$
  SELECT EXISTS(SELECT 1 FROM public.profiles p WHERE p.id=auth.uid()
    AND p.role='customer' AND p.account_status='active'
    AND p.deletion_state IS DISTINCT FROM 'completed')
$$;

CREATE FUNCTION lavairan_private.owns_business(p_id uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = '' SET row_security = off AS $$
  SELECT EXISTS(SELECT 1 FROM public.businesses b
    WHERE b.id=p_id AND b.owner_id=auth.uid())
$$;

CREATE FUNCTION lavairan_private.public_business(p_id uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = '' SET row_security = off AS $$
  SELECT EXISTS(SELECT 1 FROM public.businesses b
    WHERE b.id=p_id AND b.content_status='published'
      AND lavairan_private.profile_active(b.owner_id))
$$;

CREATE FUNCTION lavairan_private.owns_ad(p_id uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = '' SET row_security = off AS $$
  SELECT EXISTS(SELECT 1 FROM public.advertisements a
    WHERE a.id=p_id AND a.owner_id=auth.uid())
$$;

CREATE FUNCTION lavairan_private.ad_currently_paid(p_id uuid, p_owner uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = '' SET row_security = off AS $$
  SELECT EXISTS(SELECT 1 FROM public.ad_purchases ap
    WHERE ap.ad_id=p_id AND ap.owner_id=p_owner AND ap.payment_verified AND ap.is_active
      AND ap.starts_at<=now() AND ap.expires_at>now())
$$;

-- A purchasable plan must have a configured billing period and current price.
-- This is an eligibility check, NOT evidence that a processor received money.
CREATE FUNCTION lavairan_private.plan_amount(p_plan uuid, p_product text)
RETURNS integer LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = '' SET row_security = off AS $$
  SELECT pr.price_cents FROM public.pricing_plans pp
  JOIN public.product_types pt ON pt.id=pp.product_type_id
  JOIN public.pricing pr ON pr.plan_id=pp.id
  WHERE pp.id=p_plan AND pt.name=p_product AND pp.is_purchasable AND pp.billing_period>0
    AND pr.valid_from<=now() AND (pr.valid_until IS NULL OR pr.valid_until>now())
  ORDER BY pr.valid_from DESC, pr.created_at DESC, pr.id DESC LIMIT 1
$$;

REVOKE ALL ON ALL FUNCTIONS IN SCHEMA lavairan_private FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA lavairan_private TO anon, authenticated, service_role;

-- Revoke default PUBLIC execution on sensitive RPCs. Role-specific grants follow.
REVOKE ALL ON FUNCTION public.get_current_admin() FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.get_current_admin() TO anon, authenticated, service_role;

-- Replace only policies on this project's 19 known application tables.
DO $policies$
DECLARE rec record;
BEGIN
  FOR rec IN SELECT schemaname,tablename,policyname FROM pg_policies
    WHERE schemaname='public' AND tablename IN (
      'profiles','audit_logs','customer_notifications','businesses','business_categories',
      'business_listings','events','advertisements','ad_purchases','listing_purchases',
      'ad_slots','categories','states','cities','regional_groups','regional_group_states',
      'product_types','pricing_plans','pricing')
  LOOP
    EXECUTE format('DROP POLICY %I ON %I.%I',rec.policyname,rec.schemaname,rec.tablename);
  END LOOP;
END
$policies$;

-- Profiles: no self-referential policies. Protected fields are guarded below.
CREATE POLICY profile_read ON public.profiles FOR SELECT TO authenticated
  USING (id=auth.uid() OR lavairan_private.is_admin());
CREATE POLICY profile_update ON public.profiles FOR UPDATE TO authenticated
  USING ((id=auth.uid() AND lavairan_private.profile_active(id)) OR lavairan_private.is_admin())
  WITH CHECK ((id=auth.uid() AND lavairan_private.profile_active(id)) OR lavairan_private.is_admin());
CREATE POLICY audit_read ON public.audit_logs FOR SELECT TO authenticated USING (lavairan_private.is_admin());

CREATE POLICY notifications_read ON public.customer_notifications FOR SELECT TO authenticated
  USING (user_id=auth.uid() OR lavairan_private.is_admin());
CREATE POLICY notifications_update ON public.customer_notifications FOR UPDATE TO authenticated
  USING (user_id=auth.uid() AND lavairan_private.profile_active(user_id))
  WITH CHECK (user_id=auth.uid() AND lavairan_private.profile_active(user_id));

CREATE POLICY published_business ON public.businesses FOR SELECT TO anon,authenticated
  USING (content_status='published' AND lavairan_private.profile_active(owner_id));
CREATE POLICY business_owner_read ON public.businesses FOR SELECT TO authenticated
  USING (owner_id=auth.uid() OR lavairan_private.is_admin());
CREATE POLICY business_insert ON public.businesses FOR INSERT TO authenticated
  WITH CHECK (owner_id=auth.uid() AND lavairan_private.active_customer());
CREATE POLICY business_update ON public.businesses FOR UPDATE TO authenticated
  USING ((owner_id=auth.uid() AND lavairan_private.active_customer()) OR lavairan_private.is_admin())
  WITH CHECK ((owner_id=auth.uid() AND lavairan_private.active_customer()) OR lavairan_private.is_admin());
CREATE POLICY business_delete ON public.businesses FOR DELETE TO authenticated
  USING (owner_id=auth.uid() AND lavairan_private.active_customer());

CREATE POLICY business_category_read ON public.business_categories FOR SELECT TO anon,authenticated
  USING (lavairan_private.public_business(business_id));
CREATE POLICY own_business_category_read ON public.business_categories FOR SELECT TO authenticated
  USING (lavairan_private.owns_business(business_id) OR lavairan_private.is_admin());
CREATE POLICY business_category_insert ON public.business_categories FOR INSERT TO authenticated
  WITH CHECK (lavairan_private.active_customer() AND lavairan_private.owns_business(business_id));
CREATE POLICY business_category_delete ON public.business_categories FOR DELETE TO authenticated
  USING (lavairan_private.active_customer() AND lavairan_private.owns_business(business_id));

-- Free and premium directory listings are both public when published.
CREATE POLICY listing_public_read ON public.business_listings FOR SELECT TO anon,authenticated
  USING (content_status='published' AND lavairan_private.public_business(business_id));
CREATE POLICY listing_owner_read ON public.business_listings FOR SELECT TO authenticated
  USING (lavairan_private.owns_business(business_id) OR lavairan_private.is_admin());
CREATE POLICY listing_insert ON public.business_listings FOR INSERT TO authenticated
  WITH CHECK (lavairan_private.active_customer() AND lavairan_private.owns_business(business_id) AND tier='free');
CREATE POLICY listing_update ON public.business_listings FOR UPDATE TO authenticated
  USING ((lavairan_private.active_customer() AND lavairan_private.owns_business(business_id)) OR lavairan_private.is_admin())
  WITH CHECK ((lavairan_private.active_customer() AND lavairan_private.owns_business(business_id)) OR lavairan_private.is_admin());

CREATE POLICY event_public_read ON public.events FOR SELECT TO anon,authenticated
  USING (content_status='published' AND lavairan_private.profile_active(owner_id)
    AND (business_id IS NULL OR lavairan_private.public_business(business_id)));
CREATE POLICY event_owner_read ON public.events FOR SELECT TO authenticated
  USING (owner_id=auth.uid() OR lavairan_private.is_admin());
CREATE POLICY event_insert ON public.events FOR INSERT TO authenticated
  WITH CHECK (owner_id=auth.uid() AND lavairan_private.active_customer()
    AND (business_id IS NULL OR lavairan_private.owns_business(business_id)));
CREATE POLICY event_update ON public.events FOR UPDATE TO authenticated
  USING ((owner_id=auth.uid() AND lavairan_private.active_customer()) OR lavairan_private.is_admin())
  WITH CHECK ((owner_id=auth.uid() AND lavairan_private.active_customer()
    AND (business_id IS NULL OR lavairan_private.owns_business(business_id))) OR lavairan_private.is_admin());
CREATE POLICY event_delete ON public.events FOR DELETE TO authenticated
  USING (owner_id=auth.uid() AND lavairan_private.active_customer());

CREATE POLICY ad_public_read ON public.advertisements FOR SELECT TO anon,authenticated
  USING (content_status='published' AND lavairan_private.profile_active(owner_id)
    AND lavairan_private.ad_currently_paid(id,owner_id));
CREATE POLICY ad_owner_read ON public.advertisements FOR SELECT TO authenticated
  USING (owner_id=auth.uid() OR lavairan_private.is_admin());
CREATE POLICY ad_insert ON public.advertisements FOR INSERT TO authenticated
  WITH CHECK (owner_id=auth.uid() AND lavairan_private.active_customer()
    AND (business_id IS NULL OR lavairan_private.owns_business(business_id))
    AND content_status='draft');
CREATE POLICY ad_update ON public.advertisements FOR UPDATE TO authenticated
  USING ((owner_id=auth.uid() AND lavairan_private.active_customer()) OR lavairan_private.is_admin())
  WITH CHECK ((owner_id=auth.uid() AND lavairan_private.active_customer()
    AND (business_id IS NULL OR lavairan_private.owns_business(business_id))
    AND (content_status<>'published' OR lavairan_private.ad_currently_paid(id,owner_id)))
    OR lavairan_private.is_admin());
CREATE POLICY ad_delete ON public.advertisements FOR DELETE TO authenticated
  USING (owner_id=auth.uid() AND lavairan_private.active_customer());

-- Payments: client may create a pending record only, with the correct owner,
-- product class and configured price. No authenticated direct UPDATE/DELETE.
CREATE POLICY ad_purchase_read ON public.ad_purchases FOR SELECT TO authenticated
  USING (owner_id=auth.uid() OR lavairan_private.is_admin());
CREATE POLICY ad_purchase_insert ON public.ad_purchases FOR INSERT TO authenticated
  WITH CHECK (owner_id=auth.uid() AND lavairan_private.active_customer()
    AND lavairan_private.owns_ad(ad_id) AND NOT payment_verified AND NOT is_active
    AND payment_verified_at IS NULL AND payment_verified_idempotency_key IS NULL
    AND price_cents_paid::bigint = lavairan_private.plan_amount(plan_id,'Advertisement')::bigint * quantity
    AND expires_at IS NOT NULL AND expires_at>starts_at);

CREATE POLICY listing_purchase_read ON public.listing_purchases FOR SELECT TO authenticated
  USING (owner_id=auth.uid() OR lavairan_private.is_admin());
CREATE POLICY listing_purchase_insert ON public.listing_purchases FOR INSERT TO authenticated
  WITH CHECK (owner_id=auth.uid() AND lavairan_private.active_customer()
    AND lavairan_private.owns_business(business_id) AND NOT payment_verified AND NOT is_active
    AND payment_verified_at IS NULL AND payment_verified_idempotency_key IS NULL
    AND price_cents_paid = lavairan_private.plan_amount(plan_id,'Directory Listing')
    AND expires_at IS NOT NULL AND expires_at>starts_at);

CREATE POLICY slots_admin_read ON public.ad_slots FOR SELECT TO authenticated USING (lavairan_private.is_admin());
-- Slot assignment remains a trusted backend operation; no customer writes.

CREATE POLICY public_categories_read ON public.categories FOR SELECT TO anon,authenticated USING (TRUE);
CREATE POLICY admin_categories_manage ON public.categories FOR ALL TO authenticated USING (lavairan_private.is_admin()) WITH CHECK (lavairan_private.is_admin());
CREATE POLICY public_states_read ON public.states FOR SELECT TO anon,authenticated USING (TRUE);
CREATE POLICY admin_states_manage ON public.states FOR ALL TO authenticated USING (lavairan_private.is_admin()) WITH CHECK (lavairan_private.is_admin());
CREATE POLICY public_cities_read ON public.cities FOR SELECT TO anon,authenticated USING (TRUE);
CREATE POLICY admin_cities_manage ON public.cities FOR ALL TO authenticated USING (lavairan_private.is_admin()) WITH CHECK (lavairan_private.is_admin());
CREATE POLICY public_regional_groups_read ON public.regional_groups FOR SELECT TO anon,authenticated USING (TRUE);
CREATE POLICY admin_regional_groups_manage ON public.regional_groups FOR ALL TO authenticated USING (lavairan_private.is_admin()) WITH CHECK (lavairan_private.is_admin());
CREATE POLICY public_regional_group_states_read ON public.regional_group_states FOR SELECT TO anon,authenticated USING (TRUE);
CREATE POLICY admin_regional_group_states_manage ON public.regional_group_states FOR ALL TO authenticated USING (lavairan_private.is_admin()) WITH CHECK (lavairan_private.is_admin());
CREATE POLICY public_product_types_read ON public.product_types FOR SELECT TO anon,authenticated USING (TRUE);
CREATE POLICY admin_product_types_manage ON public.product_types FOR ALL TO authenticated USING (lavairan_private.is_admin()) WITH CHECK (lavairan_private.is_admin());
CREATE POLICY public_pricing_plans_read ON public.pricing_plans FOR SELECT TO anon,authenticated USING (is_purchasable AND billing_period>0);
CREATE POLICY admin_pricing_plans_manage ON public.pricing_plans FOR ALL TO authenticated USING (lavairan_private.is_admin()) WITH CHECK (lavairan_private.is_admin());
CREATE POLICY public_pricing_read ON public.pricing FOR SELECT TO anon,authenticated USING (valid_from<=now() AND (valid_until IS NULL OR valid_until>now()) AND EXISTS(SELECT 1 FROM public.pricing_plans pp WHERE pp.id=plan_id AND pp.is_purchasable AND pp.billing_period>0));
CREATE POLICY admin_pricing_manage ON public.pricing FOR ALL TO authenticated USING (lavairan_private.is_admin()) WITH CHECK (lavairan_private.is_admin());

-- Guard restricted columns and direct modifications, including when a client
-- attempts to use a direct REST write rather than the approved workflow.
CREATE OR REPLACE FUNCTION public.set_updated_at()
RETURNS trigger LANGUAGE plpgsql SET search_path='' AS $$
BEGIN NEW.updated_at=now(); RETURN NEW; END
$$;
-- These four tables do not have an updated_at column in migration 001.
DROP TRIGGER ad_purchases_updated_at ON public.ad_purchases;
DROP TRIGGER listing_purchases_updated_at ON public.listing_purchases;
DROP TRIGGER pricing_updated_at ON public.pricing;
DROP TRIGGER pricing_plans_updated_at ON public.pricing_plans;

CREATE OR REPLACE FUNCTION public.prevent_customer_role_change()
RETURNS trigger LANGUAGE plpgsql SET search_path='' AS $$
BEGIN
  IF current_user IN ('anon','authenticated') AND
    (NEW.id IS DISTINCT FROM OLD.id OR NEW.role IS DISTINCT FROM OLD.role
     OR NEW.account_status IS DISTINCT FROM OLD.account_status
     OR NEW.deletion_state IS DISTINCT FROM OLD.deletion_state
     OR NEW.deletion_requested_at IS DISTINCT FROM OLD.deletion_requested_at
     OR NEW.deletion_confirmed_at IS DISTINCT FROM OLD.deletion_confirmed_at
     OR NEW.deletion_reason IS DISTINCT FROM OLD.deletion_reason) THEN
    -- Admin account/role changes must use trusted workflow as well.
    RAISE EXCEPTION 'Protected profile fields require an authorized account workflow' USING ERRCODE='42501';
  END IF;
  RETURN NEW;
END
$$;
CREATE OR REPLACE FUNCTION public.prevent_suspension_bypass()
RETURNS trigger LANGUAGE plpgsql SET search_path='' AS $$
BEGIN RETURN NEW; END
$$;

CREATE FUNCTION lavairan_private.guard_notification()
RETURNS trigger LANGUAGE plpgsql SET search_path='' AS $$
BEGIN
  IF current_user IN ('anon','authenticated') AND
    (NEW.id IS DISTINCT FROM OLD.id OR NEW.user_id IS DISTINCT FROM OLD.user_id
      OR NEW.title IS DISTINCT FROM OLD.title OR NEW.message IS DISTINCT FROM OLD.message
      OR NEW.reason IS DISTINCT FROM OLD.reason OR NEW.notification_type IS DISTINCT FROM OLD.notification_type
      OR NEW.created_at IS DISTINCT FROM OLD.created_at) THEN
    RAISE EXCEPTION 'Only notification read status can be updated' USING ERRCODE='42501';
  END IF;
  RETURN NEW;
END
$$;
CREATE TRIGGER guard_notification_update BEFORE UPDATE ON public.customer_notifications
 FOR EACH ROW EXECUTE FUNCTION lavairan_private.guard_notification();

CREATE OR REPLACE FUNCTION public.prevent_tier_modification()
RETURNS trigger LANGUAGE plpgsql SET search_path='' AS $$
BEGIN
  IF current_user IN ('anon','authenticated') THEN
    IF NEW.tier IS DISTINCT FROM OLD.tier OR NEW.business_id IS DISTINCT FROM OLD.business_id THEN
      RAISE EXCEPTION 'Listing tier and ownership require the trusted workflow' USING ERRCODE='42501';
    END IF;
    IF OLD.content_status='suspended' AND NEW.content_status<>'suspended' THEN
      RAISE EXCEPTION 'Suspended listing requires administrator workflow' USING ERRCODE='42501';
    END IF;
  END IF;
  RETURN NEW;
END
$$;

-- Retain original trigger names for the test suite. Ads/events have no is_active
-- column; the publication state and subscription state are separate.
CREATE OR REPLACE FUNCTION public.prevent_active_suspended_conflict()
RETURNS trigger LANGUAGE plpgsql SET search_path='' AS $$
BEGIN
  IF TG_OP='UPDATE' AND current_user IN ('anon','authenticated') THEN
    IF NEW.owner_id IS DISTINCT FROM OLD.owner_id OR NEW.id IS DISTINCT FROM OLD.id THEN
      RAISE EXCEPTION 'Content ownership cannot be changed directly' USING ERRCODE='42501';
    END IF;
    IF OLD.content_status='suspended' AND NEW.content_status<>'suspended' THEN
      RAISE EXCEPTION 'Suspended content requires administrator workflow' USING ERRCODE='42501';
    END IF;
    IF OLD.content_status<>'suspended' AND NEW.content_status='suspended'
        AND lavairan_private.is_admin() THEN
      RAISE EXCEPTION 'Use the suspension RPC to record audit and notification' USING ERRCODE='42501';
    END IF;
  END IF;
  RETURN NEW;
END
$$;
CREATE TRIGGER guard_business_content BEFORE UPDATE ON public.businesses
  FOR EACH ROW EXECUTE FUNCTION public.prevent_active_suspended_conflict();

CREATE OR REPLACE FUNCTION public.prevent_payment_verification_bypass()
RETURNS trigger LANGUAGE plpgsql SET search_path='' AS $$
BEGIN
  IF current_user IN ('anon','authenticated') THEN
    IF TG_OP='UPDATE' OR NEW.payment_verified OR NEW.is_active
      OR NEW.payment_verified_at IS NOT NULL OR NEW.payment_verified_idempotency_key IS NOT NULL THEN
      RAISE EXCEPTION 'Payment verification requires trusted backend service' USING ERRCODE='42501';
    END IF;
  END IF;
  RETURN NEW;
END
$$;
-- INSERT was not covered by migration 004's original payment protection.
CREATE TRIGGER prevent_ad_payment_insert_bypass BEFORE INSERT ON public.ad_purchases
  FOR EACH ROW EXECUTE FUNCTION public.prevent_payment_verification_bypass();
CREATE TRIGGER prevent_listing_payment_insert_bypass BEFORE INSERT ON public.listing_purchases
  FOR EACH ROW EXECUTE FUNCTION public.prevent_payment_verification_bypass();

CREATE OR REPLACE FUNCTION public.auto_deactivate_expired_subscriptions()
RETURNS trigger LANGUAGE plpgsql SET search_path='' AS $$
BEGIN
  IF NEW.expires_at IS NOT NULL AND NEW.expires_at<=now() THEN
    NEW.is_active=FALSE;
  END IF;
  RETURN NEW;
END
$$;

CREATE OR REPLACE FUNCTION public.prevent_subscription_inactive_ad()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path='' SET row_security=off AS $$
BEGIN
  IF NEW.is_active AND NOT EXISTS(
    SELECT 1 FROM public.advertisements a WHERE a.id=NEW.ad_id
       AND a.owner_id=NEW.owner_id AND a.content_status<>'suspended'
       AND lavairan_private.profile_active(a.owner_id)) THEN
    RAISE EXCEPTION 'Cannot activate subscription for suspended or unavailable advertisement' USING ERRCODE='P0003';
  END IF;
  RETURN NEW;
END
$$;

CREATE OR REPLACE FUNCTION public.cascade_suspend_to_subscriptions()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path='' SET row_security=off AS $$
BEGIN
  IF NEW.content_status='suspended' AND OLD.content_status IS DISTINCT FROM 'suspended' THEN
    IF TG_TABLE_NAME='advertisements' THEN
      UPDATE public.ad_purchases SET is_active=FALSE WHERE ad_id=NEW.id;
    ELSIF TG_TABLE_NAME='business_listings' THEN
      UPDATE public.listing_purchases SET is_active=FALSE WHERE business_id=NEW.business_id;
    END IF;
  END IF;
  RETURN NEW;
END
$$;
CREATE TRIGGER cascade_suspend_listing_subscriptions AFTER UPDATE ON public.business_listings
 FOR EACH ROW EXECUTE FUNCTION public.cascade_suspend_to_subscriptions();

CREATE OR REPLACE FUNCTION public.prevent_deleted_account_operations()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path='' SET row_security=off AS $$
BEGIN
  IF auth.uid() IS NOT NULL AND EXISTS(
      SELECT 1 FROM public.profiles p WHERE p.id=auth.uid()
       AND (p.deletion_state='completed' OR p.account_status='deleted')) THEN
    RAISE EXCEPTION 'Cannot perform operations with deleted account' USING ERRCODE='42501';
  END IF;
  IF TG_OP='DELETE' THEN RETURN OLD; END IF;
  RETURN NEW;
END
$$;

CREATE OR REPLACE FUNCTION public.notify_on_deletion_completion()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path='' SET row_security=off AS $$
BEGIN
  IF NEW.deletion_state='completed' AND OLD.deletion_state IS DISTINCT FROM 'completed' THEN
    INSERT INTO public.customer_notifications(user_id,notification_type,title,message)
    VALUES (NEW.id,'account_deleted','Account deleted','Your account deletion has been completed.');
  END IF;
  RETURN NEW;
END
$$;

-- RPC authorization, suspension and account deletion.
CREATE OR REPLACE FUNCTION public.require_admin_access()
RETURNS boolean LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path='' SET row_security=off AS $$
BEGIN
  IF public.get_current_admin() IS NULL THEN
    RAISE EXCEPTION 'Admin access required' USING ERRCODE='P0001';
  END IF;
  RETURN TRUE;
END
$$;

CREATE OR REPLACE FUNCTION public.suspend_business(p_business_id uuid,p_reason text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' SET row_security=off AS $$
DECLARE v_owner uuid; v_admin uuid;
BEGIN
  PERFORM public.require_admin_access(); v_admin:=public.get_current_admin();
  IF NULLIF(btrim(p_reason),'') IS NULL THEN RAISE EXCEPTION 'Suspension reason required' USING ERRCODE='P0003'; END IF;
  SELECT owner_id INTO v_owner FROM public.businesses WHERE id=p_business_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Business not found' USING ERRCODE='P0002'; END IF;
  UPDATE public.businesses SET content_status='suspended',suspended_at=now() WHERE id=p_business_id;
  UPDATE public.business_listings SET content_status='suspended' WHERE business_id=p_business_id;
  UPDATE public.events SET content_status='suspended',suspended_at=now() WHERE business_id=p_business_id;
  UPDATE public.advertisements SET content_status='suspended',suspended_at=now() WHERE business_id=p_business_id;
  UPDATE public.listing_purchases SET is_active=FALSE WHERE business_id=p_business_id;
  INSERT INTO public.audit_logs(admin_user_id,actor_user_id,action,resource_type,resource_id,reason,details)
    VALUES(v_admin,v_admin,'suspend','business',p_business_id,p_reason,jsonb_build_object('owner_id',v_owner));
  INSERT INTO public.customer_notifications(user_id,notification_type,title,message,reason)
    VALUES(v_owner,'business_suspended','Business suspended','Your business and associated content have been suspended.',p_reason);
  RETURN jsonb_build_object('success',TRUE,'business_id',p_business_id);
END
$$;

CREATE OR REPLACE FUNCTION public.suspend_advertisement(p_ad_id uuid,p_reason text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' SET row_security=off AS $$
DECLARE v_owner uuid; v_admin uuid;
BEGIN
  PERFORM public.require_admin_access(); v_admin:=public.get_current_admin();
  IF NULLIF(btrim(p_reason),'') IS NULL THEN RAISE EXCEPTION 'Suspension reason required' USING ERRCODE='P0003'; END IF;
  SELECT owner_id INTO v_owner FROM public.advertisements WHERE id=p_ad_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Advertisement not found' USING ERRCODE='P0002'; END IF;
  UPDATE public.advertisements SET content_status='suspended',suspended_at=now() WHERE id=p_ad_id;
  UPDATE public.ad_purchases SET is_active=FALSE WHERE ad_id=p_ad_id;
  INSERT INTO public.audit_logs(admin_user_id,actor_user_id,action,resource_type,resource_id,reason,details)
    VALUES(v_admin,v_admin,'suspend','advertisement',p_ad_id,p_reason,jsonb_build_object('owner_id',v_owner));
  INSERT INTO public.customer_notifications(user_id,notification_type,title,message,reason)
    VALUES(v_owner,'ad_suspended','Advertisement suspended','Your advertisement has been suspended.',p_reason);
  -- Keep the slot reservation intact; release/grace-period logic is separate.
  RETURN jsonb_build_object('success',TRUE,'ad_id',p_ad_id);
END
$$;

CREATE OR REPLACE FUNCTION public.suspend_customer_account(p_user_id uuid,p_reason text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' SET row_security=off AS $$
DECLARE v_admin uuid;
BEGIN
  PERFORM public.require_admin_access(); v_admin:=public.get_current_admin();
  IF NULLIF(btrim(p_reason),'') IS NULL THEN RAISE EXCEPTION 'Suspension reason required' USING ERRCODE='P0003'; END IF;
  UPDATE public.profiles SET account_status='suspended'
   WHERE id=p_user_id AND role='customer' AND account_status<>'deleted';
  IF NOT FOUND THEN RAISE EXCEPTION 'Customer not found or already deleted' USING ERRCODE='P0002'; END IF;
  UPDATE public.businesses SET content_status='suspended',suspended_at=now() WHERE owner_id=p_user_id;
  UPDATE public.business_listings SET content_status='suspended'
   WHERE business_id IN (SELECT id FROM public.businesses WHERE owner_id=p_user_id);
  UPDATE public.events SET content_status='suspended',suspended_at=now() WHERE owner_id=p_user_id;
  UPDATE public.advertisements SET content_status='suspended',suspended_at=now() WHERE owner_id=p_user_id;
  UPDATE public.ad_purchases SET is_active=FALSE WHERE owner_id=p_user_id;
  UPDATE public.listing_purchases SET is_active=FALSE WHERE owner_id=p_user_id;
  INSERT INTO public.audit_logs(admin_user_id,actor_user_id,action,resource_type,resource_id,reason)
    VALUES(v_admin,v_admin,'suspend','account',p_user_id,p_reason);
  INSERT INTO public.customer_notifications(user_id,notification_type,title,message,reason)
    VALUES(p_user_id,'account_suspended','Account suspended','Your account and associated content have been suspended.',p_reason);
  RETURN jsonb_build_object('success',TRUE,'user_id',p_user_id);
END
$$;

CREATE OR REPLACE FUNCTION public.request_account_deletion(p_user_id uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' SET row_security=off AS $$
BEGIN
  IF auth.uid() IS NULL OR auth.uid() IS DISTINCT FROM p_user_id THEN
    RAISE EXCEPTION 'Can only delete own account' USING ERRCODE='P0001';
  END IF;
  UPDATE public.profiles SET deletion_state='requested',deletion_requested_at=now()
    WHERE id=p_user_id AND role='customer' AND account_status<>'deleted' AND deletion_state IS NULL;
  IF NOT FOUND THEN RAISE EXCEPTION 'Deletion request is not available for this account or state' USING ERRCODE='P0002'; END IF;
  INSERT INTO public.audit_logs(actor_user_id,action,resource_type,resource_id)
    VALUES(p_user_id,'deletion_requested','account',p_user_id);
  INSERT INTO public.customer_notifications(user_id,notification_type,title,message)
    VALUES(p_user_id,'deletion_pending','Account deletion requested','Confirm your account deletion request within 30 days.');
  RETURN jsonb_build_object('success',TRUE,'user_id',p_user_id,'deletion_state','requested');
END
$$;

CREATE OR REPLACE FUNCTION public.confirm_account_deletion(p_user_id uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' SET row_security=off AS $$
BEGIN
  IF auth.uid() IS NULL OR auth.uid() IS DISTINCT FROM p_user_id THEN
    RAISE EXCEPTION 'Can only delete own account' USING ERRCODE='P0001';
  END IF;
  UPDATE public.profiles SET deletion_state='confirmed',deletion_confirmed_at=now()
    WHERE id=p_user_id AND role='customer' AND deletion_state='requested'
      AND deletion_requested_at>=now()-interval '30 days';
  IF NOT FOUND THEN RAISE EXCEPTION 'Account deletion must be requested first or request expired' USING ERRCODE='P0002'; END IF;
  INSERT INTO public.audit_logs(actor_user_id,action,resource_type,resource_id)
    VALUES(p_user_id,'deletion_confirmed','account',p_user_id);
  RETURN jsonb_build_object('success',TRUE,'user_id',p_user_id,'deletion_state','confirmed');
END
$$;

-- Retain the existing RPC output signature, but use the real price field
-- and return private subscription details only to owner, aal2 admin or backend.
CREATE OR REPLACE FUNCTION public.get_active_subscription_for_ad(p_ad_id uuid)
RETURNS TABLE(purchase_id uuid,owner_id uuid,is_active boolean,payment_verified boolean,expires_at timestamptz,base_price_cents integer)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' SET row_security=off AS $$
 SELECT ap.id,ap.owner_id,ap.is_active,ap.payment_verified,ap.expires_at,ap.price_cents_paid
 FROM public.ad_purchases ap
 WHERE ap.ad_id=p_ad_id AND ap.payment_verified AND ap.is_active
   AND ap.starts_at<=now() AND ap.expires_at>now()
   AND (ap.owner_id=auth.uid() OR lavairan_private.is_admin() OR auth.role()='service_role')
 ORDER BY ap.created_at DESC LIMIT 1
$$;

-- Only a trusted server may call these verification functions, AFTER it has
-- verified the real processor transaction, actual amount and buyer. These SQL
-- functions do not themselves call a payment provider.
CREATE OR REPLACE FUNCTION public.verify_ad_purchase(p_purchase_id uuid,p_idempotency_key text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' SET row_security=off AS $$
DECLARE v public.ad_purchases%ROWTYPE; a public.advertisements%ROWTYPE; amount integer; days integer;
BEGIN
  IF NULLIF(btrim(p_idempotency_key),'') IS NULL THEN RAISE EXCEPTION 'Payment key required' USING ERRCODE='P0003'; END IF;
  SELECT * INTO v FROM public.ad_purchases WHERE id=p_purchase_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Purchase not found' USING ERRCODE='P0002'; END IF;
  IF v.payment_verified THEN
    IF v.payment_verified_idempotency_key=p_idempotency_key THEN
      RETURN jsonb_build_object('success',TRUE,'idempotent',TRUE,'purchase_id',v.id);
    END IF;
    RAISE EXCEPTION 'Purchase already verified' USING ERRCODE='P0003';
  END IF;
  SELECT * INTO a FROM public.advertisements WHERE id=v.ad_id FOR UPDATE;
  IF NOT FOUND OR a.owner_id IS DISTINCT FROM v.owner_id THEN
    RAISE EXCEPTION 'Advertisement does not belong to purchaser' USING ERRCODE='P0001';
  END IF;
  IF a.content_status='suspended' OR NOT lavairan_private.profile_active(v.owner_id) THEN
    RAISE EXCEPTION 'Advertisement or account suspended' USING ERRCODE='P0003';
  END IF;
  amount:=lavairan_private.plan_amount(v.plan_id,'Advertisement');
  SELECT billing_period INTO days FROM public.pricing_plans WHERE id=v.plan_id;
  IF amount IS NULL OR days IS NULL OR days<=0 THEN RAISE EXCEPTION 'Plan is not purchasable or has no current price' USING ERRCODE='P0003'; END IF;
  IF v.price_cents_paid::bigint<>amount::bigint*v.quantity THEN RAISE EXCEPTION 'Price mismatch' USING ERRCODE='P0003'; END IF;
  IF v.starts_at>now() OR v.expires_at IS NULL OR v.expires_at<=now()
    OR v.expires_at IS DISTINCT FROM v.starts_at+make_interval(days=>days) THEN
    RAISE EXCEPTION 'Invalid subscription dates or billing period' USING ERRCODE='P0003';
  END IF;
  UPDATE public.ad_purchases SET payment_verified=TRUE,is_active=TRUE,payment_verified_at=now(),payment_verified_idempotency_key=p_idempotency_key
    WHERE id=v.id;
  INSERT INTO public.audit_logs(action,resource_type,resource_id,details)
    VALUES('ad_payment_verified','payment',v.id,jsonb_build_object('owner_id',v.owner_id,'amount_cents',v.price_cents_paid));
  INSERT INTO public.customer_notifications(user_id,notification_type,title,message)
    VALUES(v.owner_id,'ad_payment_verified','Payment verified','Your advertisement payment has been verified.');
  -- Publication/slot allocation are separate from payment verification and
  -- must also validate actual content and slot availability.
  RETURN jsonb_build_object('success',TRUE,'purchase_id',v.id,'is_active',TRUE);
END
$$;

CREATE OR REPLACE FUNCTION public.verify_listing_purchase(p_purchase_id uuid,p_idempotency_key text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' SET row_security=off AS $$
DECLARE v public.listing_purchases%ROWTYPE; b public.businesses%ROWTYPE; amount integer; days integer;
BEGIN
  IF NULLIF(btrim(p_idempotency_key),'') IS NULL THEN RAISE EXCEPTION 'Payment key required' USING ERRCODE='P0003'; END IF;
  SELECT * INTO v FROM public.listing_purchases WHERE id=p_purchase_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Purchase not found' USING ERRCODE='P0002'; END IF;
  IF v.payment_verified THEN
    IF v.payment_verified_idempotency_key=p_idempotency_key THEN
      RETURN jsonb_build_object('success',TRUE,'idempotent',TRUE,'purchase_id',v.id);
    END IF;
    RAISE EXCEPTION 'Purchase already verified' USING ERRCODE='P0003';
  END IF;
  SELECT * INTO b FROM public.businesses WHERE id=v.business_id FOR UPDATE;
  IF NOT FOUND OR b.owner_id IS DISTINCT FROM v.owner_id THEN
    RAISE EXCEPTION 'Business does not belong to purchaser' USING ERRCODE='P0001';
  END IF;
  IF b.content_status='suspended' OR NOT lavairan_private.profile_active(v.owner_id) THEN
    RAISE EXCEPTION 'Business or account suspended' USING ERRCODE='P0003';
  END IF;
  IF NOT EXISTS(SELECT 1 FROM public.business_listings bl WHERE bl.business_id=v.business_id
    AND bl.content_status<>'suspended') THEN RAISE EXCEPTION 'Active listing not found' USING ERRCODE='P0002'; END IF;
  amount:=lavairan_private.plan_amount(v.plan_id,'Directory Listing');
  SELECT billing_period INTO days FROM public.pricing_plans WHERE id=v.plan_id;
  IF amount IS NULL OR days IS NULL OR days<=0 THEN RAISE EXCEPTION 'Plan is not purchasable or has no current price' USING ERRCODE='P0003'; END IF;
  IF v.price_cents_paid<>amount THEN RAISE EXCEPTION 'Price mismatch' USING ERRCODE='P0003'; END IF;
  IF v.starts_at>now() OR v.expires_at IS NULL OR v.expires_at<=now()
    OR v.expires_at IS DISTINCT FROM v.starts_at+make_interval(days=>days) THEN
    RAISE EXCEPTION 'Invalid subscription dates or billing period' USING ERRCODE='P0003';
  END IF;
  UPDATE public.listing_purchases SET payment_verified=TRUE,is_active=TRUE,payment_verified_at=now(),payment_verified_idempotency_key=p_idempotency_key
    WHERE id=v.id;
  -- Current directory model: free listing or paid premium listing only.
  UPDATE public.business_listings SET tier='premium' WHERE business_id=v.business_id;
  INSERT INTO public.audit_logs(action,resource_type,resource_id,details)
    VALUES('listing_payment_verified','payment',v.id,jsonb_build_object('owner_id',v.owner_id,'amount_cents',v.price_cents_paid));
  INSERT INTO public.customer_notifications(user_id,notification_type,title,message)
    VALUES(v.owner_id,'listing_payment_verified','Payment verified','Your business listing has been upgraded to Premium.');
  RETURN jsonb_build_object('success',TRUE,'purchase_id',v.id,'tier_upgraded',TRUE);
END
$$;

-- PostgreSQL grants EXECUTE to PUBLIC by default; GRANT to service_role
-- without REVOKE is not an access boundary.
REVOKE ALL ON FUNCTION public.require_admin_access() FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.require_admin_access() TO authenticated;
REVOKE ALL ON FUNCTION public.suspend_business(uuid,text) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.suspend_business(uuid,text) TO authenticated;
REVOKE ALL ON FUNCTION public.suspend_advertisement(uuid,text) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.suspend_advertisement(uuid,text) TO authenticated;
REVOKE ALL ON FUNCTION public.suspend_customer_account(uuid,text) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.suspend_customer_account(uuid,text) TO authenticated;
REVOKE ALL ON FUNCTION public.request_account_deletion(uuid) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.request_account_deletion(uuid) TO authenticated;
REVOKE ALL ON FUNCTION public.confirm_account_deletion(uuid) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.confirm_account_deletion(uuid) TO authenticated;
REVOKE ALL ON FUNCTION public.get_active_subscription_for_ad(uuid) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.get_active_subscription_for_ad(uuid) TO authenticated, service_role;
REVOKE ALL ON FUNCTION public.verify_ad_purchase(uuid,text) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.verify_ad_purchase(uuid,text) TO service_role;
REVOKE ALL ON FUNCTION public.verify_listing_purchase(uuid,text) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.verify_listing_purchase(uuid,text) TO service_role;
REVOKE ALL ON FUNCTION public.set_updated_at() FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.prevent_customer_role_change() FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.prevent_suspension_bypass() FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.prevent_payment_verification_bypass() FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.prevent_tier_modification() FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.prevent_active_suspended_conflict() FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.auto_deactivate_expired_subscriptions() FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.notify_on_deletion_completion() FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.prevent_subscription_inactive_ad() FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.cascade_suspend_to_subscriptions() FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.prevent_deleted_account_operations() FROM PUBLIC, anon, authenticated, service_role;

REVOKE ALL ON FUNCTION lavairan_private.guard_notification() FROM PUBLIC, anon, authenticated, service_role;

-- No business data, prices, or slots created.
COMMIT;
