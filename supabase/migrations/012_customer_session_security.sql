-- Require an active customer and any enrolled MFA factor for private access.
BEGIN;

CREATE OR REPLACE FUNCTION lavairan_private.active_customer()
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = '' SET row_security = off AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.profiles p
    WHERE p.id = auth.uid() AND p.role = 'customer'
      AND p.account_status = 'active'
      AND p.deletion_state IS DISTINCT FROM 'completed'
      AND (COALESCE(auth.jwt()->>'aal', '') = 'aal2' OR NOT EXISTS (
        SELECT 1 FROM auth.mfa_factors f
        WHERE f.user_id = p.id AND f.status = 'verified'
      ))
  )
$$;

CREATE FUNCTION public.customer_session_ready()
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = '' SET row_security = off AS $$
  SELECT lavairan_private.active_customer()
$$;
REVOKE ALL ON FUNCTION public.customer_session_ready() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.customer_session_ready() TO authenticated;

DROP POLICY profile_read ON public.profiles;
CREATE POLICY profile_read ON public.profiles FOR SELECT TO authenticated
  USING ((id = auth.uid() AND (role = 'administrator' OR lavairan_private.active_customer()))
    OR lavairan_private.is_admin());
DROP POLICY profile_update ON public.profiles;
CREATE POLICY profile_update ON public.profiles FOR UPDATE TO authenticated
  USING ((id = auth.uid() AND lavairan_private.active_customer()) OR lavairan_private.is_admin())
  WITH CHECK ((id = auth.uid() AND lavairan_private.active_customer()) OR lavairan_private.is_admin());

DROP POLICY notifications_read ON public.customer_notifications;
CREATE POLICY notifications_read ON public.customer_notifications FOR SELECT TO authenticated
  USING ((user_id = auth.uid() AND lavairan_private.active_customer()) OR lavairan_private.is_admin());
DROP POLICY notifications_update ON public.customer_notifications;
CREATE POLICY notifications_update ON public.customer_notifications FOR UPDATE TO authenticated
  USING (user_id = auth.uid() AND lavairan_private.active_customer())
  WITH CHECK (user_id = auth.uid() AND lavairan_private.active_customer());

DROP POLICY business_owner_read ON public.businesses;
CREATE POLICY business_owner_read ON public.businesses FOR SELECT TO authenticated
  USING ((owner_id = auth.uid() AND lavairan_private.active_customer()) OR lavairan_private.is_admin());
DROP POLICY own_business_category_read ON public.business_categories;
CREATE POLICY own_business_category_read ON public.business_categories FOR SELECT TO authenticated
  USING ((lavairan_private.active_customer() AND lavairan_private.owns_business(business_id)) OR lavairan_private.is_admin());
DROP POLICY listing_owner_read ON public.business_listings;
CREATE POLICY listing_owner_read ON public.business_listings FOR SELECT TO authenticated
  USING ((lavairan_private.active_customer() AND lavairan_private.owns_business(business_id)) OR lavairan_private.is_admin());
DROP POLICY event_owner_read ON public.events;
CREATE POLICY event_owner_read ON public.events FOR SELECT TO authenticated
  USING ((owner_id = auth.uid() AND lavairan_private.active_customer()) OR lavairan_private.is_admin());
DROP POLICY ad_owner_read ON public.advertisements;
CREATE POLICY ad_owner_read ON public.advertisements FOR SELECT TO authenticated
  USING ((owner_id = auth.uid() AND lavairan_private.active_customer()) OR lavairan_private.is_admin());
DROP POLICY ad_purchase_read ON public.ad_purchases;
CREATE POLICY ad_purchase_read ON public.ad_purchases FOR SELECT TO authenticated
  USING ((owner_id = auth.uid() AND lavairan_private.active_customer()) OR lavairan_private.is_admin());
DROP POLICY listing_purchase_read ON public.listing_purchases;
CREATE POLICY listing_purchase_read ON public.listing_purchases FOR SELECT TO authenticated
  USING ((owner_id = auth.uid() AND lavairan_private.active_customer()) OR lavairan_private.is_admin());
DROP POLICY ad_reservations_owner_read ON public.ad_reservations;
CREATE POLICY ad_reservations_owner_read ON public.ad_reservations FOR SELECT TO authenticated
  USING ((owner_id = auth.uid() AND lavairan_private.active_customer()) OR lavairan_private.is_admin());

CREATE OR REPLACE FUNCTION public.request_account_deletion(p_user_id uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' SET row_security=off AS $$
BEGIN
  IF auth.uid() IS NULL OR auth.uid() IS DISTINCT FROM p_user_id OR NOT lavairan_private.active_customer() THEN
    RAISE EXCEPTION 'Active customer authentication required' USING ERRCODE='P0001';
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
  IF auth.uid() IS NULL OR auth.uid() IS DISTINCT FROM p_user_id OR NOT lavairan_private.active_customer() THEN
    RAISE EXCEPTION 'Active customer authentication required' USING ERRCODE='P0001';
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

CREATE OR REPLACE FUNCTION public.get_active_subscription_for_ad(p_ad_id uuid)
RETURNS TABLE(purchase_id uuid,owner_id uuid,is_active boolean,payment_verified boolean,expires_at timestamptz,base_price_cents integer)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' SET row_security=off AS $$
 SELECT ap.id,ap.owner_id,ap.is_active,ap.payment_verified,ap.expires_at,ap.price_cents_paid
 FROM public.ad_purchases ap
 WHERE ap.ad_id=p_ad_id AND ap.payment_verified AND ap.is_active
   AND ap.starts_at<=now() AND ap.expires_at>now()
   AND ((ap.owner_id=auth.uid() AND lavairan_private.active_customer())
     OR lavairan_private.is_admin() OR auth.role()='service_role')
 ORDER BY ap.created_at DESC LIMIT 1
$$;

COMMIT;
