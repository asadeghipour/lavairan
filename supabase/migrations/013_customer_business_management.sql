-- Customer-managed business details and public logos.
BEGIN;

CREATE OR REPLACE FUNCTION public.save_customer_business(
  p_business_id uuid,
  p_name text,
  p_description text,
  p_website_url text,
  p_phone text,
  p_email text,
  p_street_address text,
  p_city_id uuid,
  p_state_id smallint,
  p_zip_code text,
  p_category_ids uuid[],
  p_publish boolean
) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' SET row_security = off AS $$
DECLARE
  v_owner uuid := auth.uid();
  v_business_id uuid;
  v_business_status public.content_status;
  v_listing_status public.content_status;
  v_listing_id uuid;
  v_publish boolean := COALESCE(p_publish, false);
BEGIN
  IF v_owner IS NULL OR NOT lavairan_private.active_customer() THEN
    RAISE EXCEPTION 'Active customer session required' USING ERRCODE = '42501';
  END IF;
  IF p_name IS NULL OR char_length(btrim(p_name)) NOT BETWEEN 1 AND 160
     OR p_description IS NOT NULL AND char_length(p_description) > 2000
     OR p_website_url IS NOT NULL AND (
       char_length(p_website_url) > 2048 OR p_website_url !~* '^https?://[^/[:space:]]+' OR p_website_url ~ '[[:space:]]'
     )
     OR p_phone IS NOT NULL AND (char_length(p_phone) > 30 OR p_phone !~ '^\+?[0-9\-\(\)\s]+$')
     OR p_email IS NOT NULL AND (char_length(p_email) > 254 OR p_email !~ '^[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}$')
     OR p_street_address IS NOT NULL AND char_length(p_street_address) > 200
     OR p_zip_code IS NOT NULL AND char_length(p_zip_code) > 20 THEN
    RAISE EXCEPTION 'Business details are invalid' USING ERRCODE = '22023';
  END IF;
  IF p_state_id IS NULL OR NOT EXISTS (
    SELECT 1 FROM public.states s WHERE s.id = p_state_id
  ) OR p_city_id IS NOT NULL AND NOT EXISTS (
    SELECT 1 FROM public.cities c WHERE c.id = p_city_id AND c.state_id = p_state_id
  ) OR p_category_ids IS NULL OR cardinality(p_category_ids) NOT BETWEEN 1 AND 20
    OR array_position(p_category_ids, NULL::uuid) IS NOT NULL OR EXISTS (
    SELECT 1 FROM unnest(p_category_ids) category_id
    WHERE NOT EXISTS (SELECT 1 FROM public.categories c WHERE c.id = category_id)
  ) THEN
    RAISE EXCEPTION 'Choose a valid category and location' USING ERRCODE = '22023';
  END IF;

  IF p_business_id IS NULL THEN
    INSERT INTO public.businesses (
      owner_id, name, description, website_url, phone, email, street_address,
      city_id, state_id, zip_code, content_status, published_at
    ) VALUES (
      v_owner, btrim(p_name), NULLIF(btrim(p_description), ''), NULLIF(btrim(p_website_url), ''),
      NULLIF(btrim(p_phone), ''), NULLIF(btrim(p_email), ''), NULLIF(btrim(p_street_address), ''),
      p_city_id, p_state_id, NULLIF(btrim(p_zip_code), ''),
      CASE WHEN v_publish THEN 'published'::public.content_status ELSE 'draft'::public.content_status END,
      CASE WHEN v_publish THEN now() ELSE NULL END
    ) RETURNING id INTO v_business_id;
    INSERT INTO public.business_listings (business_id, tier, content_status, published_at)
    VALUES (
      v_business_id, 'free',
      CASE WHEN v_publish THEN 'published'::public.content_status ELSE 'draft'::public.content_status END,
      CASE WHEN v_publish THEN now() ELSE NULL END
    );
  ELSE
    SELECT b.content_status INTO v_business_status
    FROM public.businesses b
    WHERE b.id = p_business_id AND b.owner_id = v_owner
    FOR UPDATE;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'Business not found' USING ERRCODE = '42501';
    END IF;
    v_business_id := p_business_id;

    SELECT bl.id, bl.content_status INTO v_listing_id, v_listing_status
    FROM public.business_listings bl
    WHERE bl.business_id = v_business_id
    FOR UPDATE;
    IF NOT FOUND THEN
      INSERT INTO public.business_listings (business_id, tier, content_status)
      VALUES (v_business_id, 'free', 'draft')
      RETURNING id, content_status INTO v_listing_id, v_listing_status;
    END IF;

    IF v_business_status = 'suspended' OR v_listing_status = 'suspended' THEN
      v_publish := false;
    END IF;

    UPDATE public.businesses SET
      name = btrim(p_name),
      description = NULLIF(btrim(p_description), ''),
      website_url = NULLIF(btrim(p_website_url), ''),
      phone = NULLIF(btrim(p_phone), ''),
      email = NULLIF(btrim(p_email), ''),
      street_address = NULLIF(btrim(p_street_address), ''),
      city_id = p_city_id,
      state_id = p_state_id,
      zip_code = NULLIF(btrim(p_zip_code), ''),
      content_status = CASE
        WHEN v_business_status = 'suspended' THEN v_business_status
        WHEN v_listing_status = 'suspended' THEN v_business_status
        WHEN v_publish THEN 'published'::public.content_status
        ELSE 'draft'::public.content_status
      END,
      published_at = CASE
        WHEN v_business_status = 'suspended' OR v_listing_status = 'suspended' THEN published_at
        WHEN v_publish THEN COALESCE(published_at, now())
        ELSE NULL
      END
    WHERE id = v_business_id;

    UPDATE public.business_listings SET
      content_status = CASE
        WHEN v_listing_status = 'suspended' THEN v_listing_status
        WHEN v_business_status = 'suspended' THEN v_listing_status
        WHEN v_publish THEN 'published'::public.content_status
        ELSE 'draft'::public.content_status
      END,
      published_at = CASE
        WHEN v_listing_status = 'suspended' OR v_business_status = 'suspended' THEN published_at
        WHEN v_publish THEN COALESCE(published_at, now())
        ELSE NULL
      END
    WHERE id = v_listing_id;
  END IF;

  DELETE FROM public.business_categories
  WHERE business_id = v_business_id AND NOT (category_id = ANY(p_category_ids));
  INSERT INTO public.business_categories (business_id, category_id)
  SELECT v_business_id, category_id
  FROM (SELECT DISTINCT unnest(p_category_ids) AS category_id) categories
  ON CONFLICT (business_id, category_id) DO NOTHING;

  RETURN v_business_id;
END
$$;

REVOKE ALL ON FUNCTION public.save_customer_business(
  uuid, text, text, text, text, text, text, uuid, smallint, text, uuid[], boolean
) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.save_customer_business(
  uuid, text, text, text, text, text, text, uuid, smallint, text, uuid[], boolean
) TO authenticated;

CREATE OR REPLACE FUNCTION public.prevent_tier_modification()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = ''
AS $$
BEGIN
  IF auth.uid() IS NOT NULL AND OLD.tier IS DISTINCT FROM NEW.tier AND EXISTS (
    SELECT 1 FROM public.businesses b
    WHERE b.id = OLD.business_id AND b.owner_id = auth.uid()
  ) THEN
    RAISE EXCEPTION 'Tier can only be modified via premium upgrade purchase' USING ERRCODE = 'P0001';
  END IF;
  RETURN NEW;
END
$$;

INSERT INTO storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
VALUES ('business-logos', 'business-logos', true, 716800, ARRAY['image/png', 'image/jpeg'])
ON CONFLICT (id) DO NOTHING;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM storage.buckets
    WHERE id = 'business-logos' AND name = 'business-logos' AND public
      AND file_size_limit = 716800
      AND allowed_mime_types = ARRAY['image/png', 'image/jpeg']::text[]
  ) THEN
    RAISE EXCEPTION 'Existing business-logos bucket configuration is incompatible';
  END IF;
END
$$;

CREATE POLICY business_logos_public_read ON storage.objects
  FOR SELECT TO anon, authenticated
  USING (bucket_id = 'business-logos');

-- Uploads are performed server-side after validating the customer, business
-- ownership, image signature, dimensions and size. Authenticated API clients
-- receive no direct write, update or delete policy for this public bucket.

COMMIT;
