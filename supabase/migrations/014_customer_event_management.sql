-- Customer-managed events and server-validated event images.
BEGIN;

CREATE FUNCTION public.save_customer_event(
  p_event_id uuid,
  p_title text,
  p_description text,
  p_venue_name text,
  p_street_address text,
  p_zip_code text,
  p_state_id smallint,
  p_city_id uuid,
  p_start_date date,
  p_start_time time,
  p_end_date date,
  p_end_time time,
  p_event_timezone text,
  p_ticket_url text,
  p_sold_out boolean,
  p_publish boolean
) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' SET row_security = off AS $$
DECLARE
  v_owner uuid := auth.uid();
  v_status public.content_status;
  v_event_id uuid;
  v_published_at timestamptz;
  v_suspended_at timestamptz;
BEGIN
  IF v_owner IS NULL OR NOT lavairan_private.active_customer() THEN
    RAISE EXCEPTION 'Active customer session required' USING ERRCODE = '42501';
  END IF;
  IF p_title IS NULL OR char_length(btrim(p_title)) NOT BETWEEN 1 AND 160
     OR p_description IS NOT NULL AND char_length(p_description) > 5000
     OR p_venue_name IS NOT NULL AND char_length(p_venue_name) > 160
     OR p_street_address IS NOT NULL AND char_length(p_street_address) > 240
     OR p_zip_code IS NOT NULL AND char_length(p_zip_code) > 20
     OR p_start_date IS NULL OR p_start_time IS NULL OR p_end_date IS NULL OR p_end_time IS NULL
     OR p_end_date < p_start_date OR (p_end_date = p_start_date AND p_end_time <= p_start_time)
     OR p_state_id IS NULL OR p_city_id IS NULL
     OR NOT EXISTS (SELECT 1 FROM public.cities c WHERE c.id = p_city_id AND c.state_id = p_state_id)
     OR p_event_timezone IS NULL OR NOT EXISTS (
       SELECT 1 FROM pg_catalog.pg_timezone_names z WHERE z.name = p_event_timezone
     )
     OR p_ticket_url IS NOT NULL AND (
       char_length(p_ticket_url) > 2048 OR p_ticket_url !~* '^https?://[^/[:space:]]+'
       OR p_ticket_url ~ '[[:space:]]'
       OR p_ticket_url ~* '^https?://[^/[:space:]]*@'
     ) THEN
    RAISE EXCEPTION 'Event details, dates, time zone, or location are invalid' USING ERRCODE = '22023';
  END IF;

  IF p_event_id IS NULL THEN
    INSERT INTO public.events (
      owner_id, title, description, venue_name, street_address, zip_code,
      state_id, city_id, start_date, start_time, end_date, end_time,
      event_timezone, ticket_url, sold_out, content_status, published_at
    ) VALUES (
      v_owner, btrim(p_title), NULLIF(btrim(p_description), ''), NULLIF(btrim(p_venue_name), ''),
      NULLIF(btrim(p_street_address), ''), NULLIF(btrim(p_zip_code), ''),
      p_state_id, p_city_id, p_start_date, p_start_time, p_end_date, p_end_time,
      p_event_timezone, NULLIF(btrim(p_ticket_url), ''), COALESCE(p_sold_out, false),
      CASE WHEN COALESCE(p_publish, false) THEN 'published'::public.content_status
           ELSE 'draft'::public.content_status END,
      CASE WHEN COALESCE(p_publish, false) THEN now() ELSE NULL END
    ) RETURNING id INTO v_event_id;
  ELSE
    SELECT e.content_status, e.published_at, e.suspended_at
    INTO v_status, v_published_at, v_suspended_at
    FROM public.events e
    WHERE e.id = p_event_id AND e.owner_id = v_owner
    FOR UPDATE;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'Event not found' USING ERRCODE = '42501';
    END IF;
    v_event_id := p_event_id;

    UPDATE public.events SET
      title = btrim(p_title),
      description = NULLIF(btrim(p_description), ''),
      venue_name = NULLIF(btrim(p_venue_name), ''),
      street_address = NULLIF(btrim(p_street_address), ''),
      zip_code = NULLIF(btrim(p_zip_code), ''),
      state_id = p_state_id,
      city_id = p_city_id,
      start_date = p_start_date,
      start_time = p_start_time,
      end_date = p_end_date,
      end_time = p_end_time,
      event_timezone = p_event_timezone,
      ticket_url = NULLIF(btrim(p_ticket_url), ''),
      sold_out = COALESCE(p_sold_out, false),
      content_status = CASE
        WHEN v_status = 'suspended' THEN v_status
        WHEN COALESCE(p_publish, false) THEN 'published'::public.content_status
        ELSE 'draft'::public.content_status
      END,
      published_at = CASE
        WHEN v_status = 'suspended' THEN v_published_at
        WHEN COALESCE(p_publish, false) THEN COALESCE(v_published_at, now())
        ELSE NULL
      END,
      suspended_at = v_suspended_at
    WHERE id = v_event_id;
  END IF;

  RETURN v_event_id;
END
$$;

REVOKE ALL ON FUNCTION public.save_customer_event(
  uuid, text, text, text, text, text, smallint, uuid, date, time, date, time, text, text, boolean, boolean
) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.save_customer_event(
  uuid, text, text, text, text, text, smallint, uuid, date, time, date, time, text, text, boolean, boolean
) TO authenticated;

INSERT INTO storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
VALUES ('event-images', 'event-images', true, 716800, ARRAY['image/png', 'image/jpeg'])
ON CONFLICT (id) DO NOTHING;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM storage.buckets
    WHERE id = 'event-images' AND name = 'event-images' AND public
      AND file_size_limit = 716800
      AND allowed_mime_types = ARRAY['image/png', 'image/jpeg']::text[]
  ) THEN
    RAISE EXCEPTION 'Existing event-images bucket configuration is incompatible';
  END IF;
END
$$;

CREATE POLICY event_images_public_read ON storage.objects
  FOR SELECT TO anon, authenticated
  USING (bucket_id = 'event-images');

-- Uploads use the server-only service client after session, MFA, and event
-- ownership checks. Authenticated API clients receive no direct write policy.

COMMIT;
