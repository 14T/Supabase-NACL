

SET statement_timeout = 0;
SET lock_timeout = 0;
SET idle_in_transaction_session_timeout = 0;
SET client_encoding = 'UTF8';
SET standard_conforming_strings = on;
SELECT pg_catalog.set_config('search_path', '', false);
SET check_function_bodies = false;
SET xmloption = content;
SET client_min_messages = warning;
SET row_security = off;

-- Ensure supabase_functions schema and a migration-time stub for http_request
-- This stub prevents migration failures when triggers reference
-- supabase_functions.http_request before runtime functions are deployed.
CREATE SCHEMA IF NOT EXISTS supabase_functions;

CREATE OR REPLACE FUNCTION supabase_functions.http_request() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    AS $$
BEGIN
  -- Migration-time stub: do nothing and return the row unchanged.
  RETURN NEW;
END;
$$;


CREATE EXTENSION IF NOT EXISTS "pg_cron" WITH SCHEMA "pg_catalog";






CREATE SCHEMA IF NOT EXISTS "languagecert";


ALTER SCHEMA "languagecert" OWNER TO "postgres";


CREATE EXTENSION IF NOT EXISTS "pg_net" WITH SCHEMA "extensions";






CREATE EXTENSION IF NOT EXISTS "pgsodium";






COMMENT ON SCHEMA "public" IS 'standard public schema';



CREATE EXTENSION IF NOT EXISTS "hstore" WITH SCHEMA "public";






CREATE EXTENSION IF NOT EXISTS "http" WITH SCHEMA "public";






CREATE EXTENSION IF NOT EXISTS "pg_graphql" WITH SCHEMA "graphql";






CREATE EXTENSION IF NOT EXISTS "pg_stat_statements" WITH SCHEMA "extensions";






CREATE EXTENSION IF NOT EXISTS "pgcrypto" WITH SCHEMA "extensions";






CREATE EXTENSION IF NOT EXISTS "pgjwt" WITH SCHEMA "extensions";






CREATE EXTENSION IF NOT EXISTS "supabase_vault" WITH SCHEMA "vault";






CREATE EXTENSION IF NOT EXISTS "uuid-ossp" WITH SCHEMA "extensions";






CREATE TYPE "public"."ai_model" AS ENUM (
    'gemini-3-flash-preview',
    'gemini-2.0-flash',
    'gemini-2.5-flash-lite',
    'gemini-flash-latest',
    'gemini-flash-lite-latest',
    'gemini-3.1-flash-lite-preview'
);


ALTER TYPE "public"."ai_model" OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."entitlements_for_user"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    AS $$
BEGIN
  -- Insert if missing; leave existing row unchanged
  INSERT INTO public.entitlements (user_id)
  VALUES (NEW.id)
  ON CONFLICT (user_id) DO NOTHING;

  RETURN NEW;
END;
$$;


ALTER FUNCTION "public"."entitlements_for_user"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."generate_tts"("text_input" "text") RETURNS "json"
    LANGUAGE "plpgsql"
    AS $$
DECLARE
  elevenlabs_api_key text := 'YOUR_ELEVENLABS_API_KEY'; -- Replace with your ElevenLabs API key
  storage_bucket text := 'audio_files'; -- Name of the Supabase Storage bucket
  file_name text := gen_random_uuid() || '.mp3'; -- Generate unique file name
  audio_response bytea; -- To store the audio binary response
  storage_path text; -- Path in Supabase Storage
  public_url text; -- Public URL of the stored audio
  inserted_id uuid; -- ID of the inserted record
BEGIN
  -- Step 1: Call ElevenLabs API to generate audio
  WITH http_response AS (
    SELECT * FROM http_post(
      'https://api.elevenlabs.io/v1/text-to-speech/21m00Tcm4TlvDq8ikWAM', -- Replace with desired voice ID
      jsonb_build_object(
        'text', text_input,
        'model_id', 'eleven_monolingual_v1',
        'voice_settings', jsonb_build_object(
          'stability', 0.5,
          'similarity_boost', 0.5
        )
      ),
      jsonb_build_object(
        'Authorization', 'Bearer ' || elevenlabs_api_key,
        'Content-Type', 'application/json',
        'Accept', 'audio/mpeg'
      )
    )
  )
  SELECT content INTO audio_response
  FROM http_response
  WHERE status = 200;

  -- Check if the API call was successful
  IF audio_response IS NULL THEN
    RAISE EXCEPTION 'Failed to generate audio from ElevenLabs API';
  END IF;

  -- Step 2: Store the audio in Supabase Storage
  storage_path := storage_bucket || '/' || file_name;

  PERFORM storage.upload(
    bucket_name := storage_bucket,
    path := file_name,
    data := audio_response,
    content_type := 'audio/mpeg'
  );

  -- Step 3: Get the public URL of the stored audio
  SELECT storage.get_public_url(storage_bucket, file_name)
  INTO public_url;

  -- Step 4: Insert the metadata into the audio_files table
  INSERT INTO audio_files (file_name, public_url, created_at)
  VALUES (file_name, public_url, NOW())
  RETURNING id INTO inserted_id;

  -- Step 5: Return the result as JSON
  RETURN json_build_object(
    'status', 'success',
    'file_name', file_name,
    'public_url', public_url,
    'inserted_id', inserted_id
  );
EXCEPTION
  WHEN OTHERS THEN
    -- Return error as JSON
    RETURN json_build_object(
      'status', 'error',
      'message', SQLERRM
    );
END;
$$;


ALTER FUNCTION "public"."generate_tts"("text_input" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."handle_promo_user"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    AS $$
declare
  new_payment_id uuid;
begin
  -- 1️⃣ Insert payment row for promotional access
  insert into public.payments (
    user_id,
    email,
    amount,
    currency,
    status,
    valid_till
  ) values (
    new.id,
    new.email,
    0,                    -- promo, so amount = 0
    'INR',
    'promo',           -- promo is treated as completed
    now() + interval '10 days'
  )
  returning id into new_payment_id;

  -- 2️⃣ Insert user_data row, linking payment_id
  insert into public.user_data (
    id,
    email,
    is_premium,
    remaining_count,
    payment_id
  ) values (
    new.id,
    new.email,
    true,
    500,               -- unlimited or large number
    new_payment_id
  );

  return new;
end;
$$;


ALTER FUNCTION "public"."handle_promo_user"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."handle_user_data"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$BEGIN
    -- Upsert into user_data
    INSERT INTO public.user_data (
        id,
        -- lang,
        display_name,
        email,
        updated_at,
        phone_number,
        avatar_url
    )
    VALUES (
        NEW.id, -- Use auth.users.id, not gen_random_uuid()
        -- COALESCE(NEW.raw_user_meta_data->>'lang', 'hi'), -- Default to 'hi' if lang is missing
        NEW.raw_user_meta_data->>'name', -- NULL if not provided
        NEW.email, -- From auth.users.email
        TO_CHAR(NOW(), 'YYYY-MM-DD HH24:MI:SS'), -- Current timestamp as TEXT
        NEW.raw_user_meta_data->>'phone_number', -- NULL if not provided
        NEW.raw_user_meta_data->>'avatar_url' -- NULL if not provided
    )
    ON CONFLICT (id)
    DO UPDATE SET
        -- lang = EXCLUDED.lang,
        display_name = EXCLUDED.display_name,
        email = EXCLUDED.email,
        updated_at = EXCLUDED.updated_at,
        phone_number = EXCLUDED.phone_number,
        practiced = COALESCE(user_data.practiced, 0), -- Preserve existing practiced value
        avatar_url = EXCLUDED.avatar_url;

    RETURN NEW;
END;$$;


ALTER FUNCTION "public"."handle_user_data"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."insert_dialogue_and_segments"("p_title" "text", "p_phrases" "text", "p_last_active" "date", "p_segments" "jsonb") RETURNS "uuid"
    LANGUAGE "plpgsql"
    AS $$
DECLARE
  v_dialogue_id UUID;
  segment_record JSONB;
BEGIN
  -- Insert into "Dialogues"
  INSERT INTO "Dialogues" (title, phrases, last_active)
  VALUES (p_title, p_phrases, p_last_active)
  RETURNING id INTO v_dialogue_id;

  -- Insert into "Segments" without word_count
  FOR segment_record IN SELECT jsonb_array_elements(p_segments)
  LOOP
    INSERT INTO "Segments" (dialogue_id, en, hi, is_en)
    VALUES (
      v_dialogue_id,
      segment_record->>'en',
      segment_record->>'hi',
      (segment_record->>'isEn')::BOOLEAN
    );
  END LOOP;

  RETURN v_dialogue_id;
END;
$$;


ALTER FUNCTION "public"."insert_dialogue_and_segments"("p_title" "text", "p_phrases" "text", "p_last_active" "date", "p_segments" "jsonb") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."insert_dialogue_and_segments"("p_title" "text", "p_phrases" "text", "p_last_active" "text", "p_occurrences" integer, "p_segments" "jsonb") RETURNS integer
    LANGUAGE "plpgsql"
    AS $$ -- Return the generated integer ID
DECLARE
  v_dialogue_id INTEGER;
  segment_record JSONB;
BEGIN
  INSERT INTO Dialogues (title, phrases, last_active, occurrences)
  VALUES (p_title, p_phrases, p_last_active, p_occurrences)
  RETURNING id INTO v_dialogue_id;

  FOR segment_record IN SELECT jsonb_array_elements(p_segments)
  LOOP
    INSERT INTO Segments (dialogue_id, en, hi, is_en)
    VALUES (
      v_dialogue_id,
      segment_record->>'en',
      segment_record->>'hi',
      (segment_record->>'isEn')::BOOLEAN
    );
  END LOOP;

  RETURN v_dialogue_id;
END;
$$;


ALTER FUNCTION "public"."insert_dialogue_and_segments"("p_title" "text", "p_phrases" "text", "p_last_active" "text", "p_occurrences" integer, "p_segments" "jsonb") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."insert_dialogue_with_segments"("data" "jsonb") RETURNS "jsonb"
    LANGUAGE "plpgsql"
    SET "search_path" TO 'public'
    AS $$DECLARE
    dialogue_id BIGINT;
    segment JSONB;
    result JSONB;
BEGIN
    -- Insert into Dialogues table with all fields
    INSERT INTO "Dialogues" (
        title,
        scenario,
        last_active,
        en_gender,
        lote_gender,
        occurrences,
        difficulty,
        tag
    )
    VALUES (
        data->'dialogue'->>'title',
        data->'dialogue'->>'scenario',
        (data->'dialogue'->>'last_active')::DATE,
        (data->'dialogue'->>'en_gender')::BOOLEAN,
        (data->'dialogue'->>'lote_gender')::BOOLEAN,
        (data->'dialogue'->>'occurrences')::BIGINT,
        data->'dialogue'->>'difficulty',
        data->'dialogue'->>'tag'
    )
    RETURNING id INTO dialogue_id;
    
    -- Insert the entire input JSON into Backup table
    INSERT INTO "Backup" (
        id,
        json
    )
    VALUES (
        dialogue_id,
        data
    );

    -- Insert all segments linked to this dialogue
    FOREACH segment IN ARRAY ARRAY(SELECT jsonb_array_elements(data->'dialogue'->'segments'))
    LOOP
        INSERT INTO "Segments" (
            dialogue_id,
            "en",
            "hi",
            "pa",
            "zh",
            "gu",
            "ta",
            is_en
        )
        VALUES (
            dialogue_id,
            segment->>'en',
            segment->>'hi',
            segment->>'pa',
            segment->>'zh',
            segment->>'gu',
            segment->>'ta',
            (segment->>'isEn')::BOOLEAN
        );
    END LOOP;
    
    -- Prepare the result with the newly created dialogue ID
    result := jsonb_build_object(
        'success', true,
        'dialogue_id', dialogue_id,
        'title', data->'dialogue'->>'title',
        'segment_count', jsonb_array_length(data->'dialogue'->'segments')
    );
    
    RETURN result;
END;$$;


ALTER FUNCTION "public"."insert_dialogue_with_segments"("data" "jsonb") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."normalize_email"() RETURNS "trigger"
    LANGUAGE "plpgsql"
    AS $$
begin
  if new.email is not null then
    new.email := lower(new.email);
  end if;
  return new;
end;$$;


ALTER FUNCTION "public"."normalize_email"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."remove_audio"("p_id" bigint, "p_lang" "text") RETURNS "text"
    LANGUAGE "plpgsql"
    AS $_$
DECLARE
  current_url text;
  filename text;
  audios_success boolean := false;
  storage_success boolean := false;
  result_text text;
BEGIN
  -- Step 1: Retrieve URL from Audios table and delete from storage
  BEGIN
    SELECT (hstore(t) -> p_lang) INTO current_url
    FROM public."Audios" t
    WHERE id = p_id;

    IF current_url IS NOT NULL THEN
      filename := split_part(current_url, '/', -1);
      DELETE FROM storage.objects
      WHERE bucket_id = 'audios' AND name = filename;
      storage_success := true;
      RAISE NOTICE 'Deleted file: % from audios bucket', filename;
    ELSE
      RAISE NOTICE 'No URL found in Audios for id % and language %', p_id, p_lang;
    END IF;
  EXCEPTION
    WHEN OTHERS THEN
      RAISE NOTICE 'Failed to delete storage file: %', SQLERRM;
  END;

  -- Step 2: Set the specified language column to NULL in Audios table
  BEGIN
    EXECUTE format('UPDATE public."Audios" SET %I = NULL WHERE id = $1', p_lang)
    USING p_id;
    audios_success := true;
    RAISE NOTICE 'Updated Audios row % for language %', p_id, p_lang;
  EXCEPTION
    WHEN undefined_column THEN
      RAISE NOTICE 'Failed to update Audios: Invalid language column %', p_lang;
    WHEN OTHERS THEN
      RAISE NOTICE 'Failed to update Audios: %', SQLERRM;
  END;

  -- Step 3: Construct result string
  result_text := 'Audios: ' || CASE WHEN audios_success THEN 'Success' ELSE 'Failed' END ||
                 ', Storage: ' || CASE WHEN storage_success THEN 'Success' ELSE 'Failed' END;

  RETURN result_text;
EXCEPTION
  WHEN OTHERS THEN
    RAISE NOTICE 'Unexpected error: %', SQLERRM;
    RETURN 'Audios: ' || CASE WHEN audios_success THEN 'Success' ELSE 'Failed' END ||
           ', Storage: ' || CASE WHEN storage_success THEN 'Success' ELSE 'Failed' END ||
           ', Error: ' || SQLERRM;
END;
$_$;


ALTER FUNCTION "public"."remove_audio"("p_id" bigint, "p_lang" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."remove_segment_and_audio"("p_id" bigint, "p_lang" "text") RETURNS "text"
    LANGUAGE "plpgsql"
    AS $_$
DECLARE
  current_url text;
  filename text;
  segment_success boolean := false;
  audios_success boolean := false;
  storage_success boolean := false;
  result_text text;
BEGIN
  -- Step 1: Set the specified language column to NULL in Segments table
  BEGIN
    EXECUTE format('UPDATE public."Segments" SET %I = NULL WHERE id = $1', p_lang)
    USING p_id;
    segment_success := true;
    RAISE NOTICE 'Updated Segments row % for language %', p_id, p_lang;
  EXCEPTION
    WHEN undefined_column THEN
      RAISE NOTICE 'Failed to update Segments: Invalid language column %', p_lang;
    WHEN OTHERS THEN
      RAISE NOTICE 'Failed to update Segments: %', SQLERRM;
  END;

  -- Step 2: Set the specified language column to NULL in Audios table
  BEGIN
    EXECUTE format('UPDATE public."Audios" SET %I = NULL WHERE id = $1', p_lang)
    USING p_id;
    audios_success := true;
    RAISE NOTICE 'Updated Audios row % for language %', p_id, p_lang;
  EXCEPTION
    WHEN undefined_column THEN
      RAISE NOTICE 'Failed to update Audios: Invalid language column %', p_lang;
    WHEN OTHERS THEN
      RAISE NOTICE 'Failed to update Audios: %', SQLERRM;
  END;

  -- Step 3: Retrieve URL from Audios table and delete from storage
  BEGIN
    SELECT (hstore(t) -> p_lang) INTO current_url
    FROM public."Audios" t
    WHERE id = p_id;

    IF current_url IS NOT NULL THEN
      filename := split_part(current_url, '/', -1);
      DELETE FROM storage.objects
      WHERE bucket_id = 'audios' AND name = filename;
      storage_success := true;
      RAISE NOTICE 'Deleted file: % from audios bucket', filename;
    ELSE
      RAISE NOTICE 'No URL found in Audios for id % and language %', p_id, p_lang;
    END IF;
  EXCEPTION
    WHEN OTHERS THEN
      RAISE NOTICE 'Failed to delete storage file: %', SQLERRM;
  END;

  -- Step 4: Construct result string
  result_text := 'Segment: ' || CASE WHEN segment_success THEN 'Success' ELSE 'Failed' END ||
                 ', Audios: ' || CASE WHEN audios_success THEN 'Success' ELSE 'Failed' END ||
                 ', Storage: ' || CASE WHEN storage_success THEN 'Success' ELSE 'Failed' END;

  RETURN result_text;
EXCEPTION
  WHEN OTHERS THEN
    RAISE NOTICE 'Unexpected error: %', SQLERRM;
    RETURN 'Segment: ' || CASE WHEN segment_success THEN 'Success' ELSE 'Failed' END ||
           ', Audios: ' || CASE WHEN audios_success THEN 'Success' ELSE 'Failed' END ||
           ', Storage: ' || CASE WHEN storage_success THEN 'Success' ELSE 'Failed' END ||
           ', Error: ' || SQLERRM;
END;
$_$;


ALTER FUNCTION "public"."remove_segment_and_audio"("p_id" bigint, "p_lang" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."results_update_mock_avg_trigger"() RETURNS "trigger"
    LANGUAGE "plpgsql"
    AS $$
BEGIN
  IF TG_OP = 'INSERT' THEN
    PERFORM public.update_mock_average_score(NEW.mock_id);

  ELSIF TG_OP = 'UPDATE' THEN
    PERFORM public.update_mock_average_score(NEW.mock_id);

  ELSIF TG_OP = 'DELETE' THEN
    PERFORM public.update_mock_average_score(OLD.mock_id);
  END IF;

  RETURN NULL;
END;
$$;


ALTER FUNCTION "public"."results_update_mock_avg_trigger"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."set_updated_at"() RETURNS "trigger"
    LANGUAGE "plpgsql"
    AS $$
begin
  new.updated_at := now();
  return new;
end;$$;


ALTER FUNCTION "public"."set_updated_at"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."trg_results_update_mock_avg_fn"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    AS $$
BEGIN
  -- Call the recalculation for the affected mock_id
  PERFORM public.update_mock_average_score(COALESCE(NEW.mock_id, OLD.mock_id));
  RETURN COALESCE(NEW, OLD);
END;
$$;


ALTER FUNCTION "public"."trg_results_update_mock_avg_fn"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."update_mock_average_score"("p_mock_id" bigint) RETURNS "void"
    LANGUAGE "sql"
    AS $$
  UPDATE public.mock_tests mt
  SET score = avg_scores.avg_score
  FROM (
    SELECT COALESCE(AVG(r.score), 0)::double precision AS avg_score
    FROM public.results r
    JOIN public.mock_tests m ON m.id = p_mock_id
    WHERE (r.dialogue_id = m.dialogue_1_id OR r.dialogue_id = m.dialogue_2_id)
      AND r.mock_id = m.id
  ) AS avg_scores
  WHERE mt.id = p_mock_id;
$$;


ALTER FUNCTION "public"."update_mock_average_score"("p_mock_id" bigint) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."update_segment_and_delete_audio"("p_id" bigint, "p_lang" "text", "new_text" "text") RETURNS "text"
    LANGUAGE "plpgsql"
    AS $_$
DECLARE
  current_url text;
  filename text;
  segment_success boolean := false;
  audios_success boolean := false;
  storage_success boolean := false;
  result_text text;
BEGIN
  -- Step 1: Retrieve URL from Audios table before updating
  BEGIN
    SELECT (hstore(t) -> p_lang) INTO current_url
    FROM public."Audios" t
    WHERE id = p_id;

    IF current_url IS NOT NULL THEN
      filename := split_part(current_url, '/', -1);
    END IF;
  EXCEPTION
    WHEN OTHERS THEN
      RAISE NOTICE 'Failed to retrieve URL from Audios: %', SQLERRM;
  END;

  -- Step 2: Update the specified language column in Segments table with new text
  BEGIN
    EXECUTE format('UPDATE public."Segments" SET %I = $1 WHERE id = $2', p_lang)
    USING new_text, p_id;
    segment_success := true;
    RAISE NOTICE 'Updated Segments row % for language % with text: %', p_id, p_lang, new_text;
  EXCEPTION
    WHEN undefined_column THEN
      RAISE NOTICE 'Failed to update Segments: Invalid language column %', p_lang;
    WHEN OTHERS THEN
      RAISE NOTICE 'Failed to update Segments: %', SQLERRM;
  END;

  -- Step 3: Set the specified language column to NULL in Audios table
  BEGIN
    EXECUTE format('UPDATE public."Audios" SET %I = NULL WHERE id = $1', p_lang)
    USING p_id;
    audios_success := true;
    RAISE NOTICE 'Updated Audios row % for language % to NULL', p_id, p_lang;
  EXCEPTION
    WHEN undefined_column THEN
      RAISE NOTICE 'Failed to update Audios: Invalid language column %', p_lang;
    WHEN OTHERS THEN
      RAISE NOTICE 'Failed to update Audios: %', SQLERRM;
  END;

  -- Step 4: Delete from storage if URL was found
  BEGIN
    IF current_url IS NOT NULL THEN
      DELETE FROM storage.objects
      WHERE bucket_id = 'audios' AND name = filename;
      storage_success := true;
      RAISE NOTICE 'Deleted file: % from audios bucket', filename;
    ELSE
      RAISE NOTICE 'No URL found in Audios for id % and language %', p_id, p_lang;
    END IF;
  EXCEPTION
    WHEN OTHERS THEN
      RAISE NOTICE 'Failed to delete storage file: %', SQLERRM;
  END;

  -- Step 5: Construct result string
  result_text := 'Segment: ' || CASE WHEN segment_success THEN 'Success' ELSE 'Failed' END ||
                 ', Audios: ' || CASE WHEN audios_success THEN 'Success' ELSE 'Failed' END ||
                 ', Storage: ' || CASE WHEN storage_success THEN 'Success' ELSE 'Failed' END;

  RETURN result_text;
EXCEPTION
  WHEN OTHERS THEN
    RAISE NOTICE 'Unexpected error: %', SQLERRM;
    RETURN 'Segment: ' || CASE WHEN segment_success THEN 'Success' ELSE 'Failed' END ||
           ', Audios: ' || CASE WHEN audios_success THEN 'Success' ELSE 'Failed' END ||
           ', Storage: ' || CASE WHEN storage_success THEN 'Success' ELSE 'Failed' END ||
           ', Error: ' || SQLERRM;
END;
$_$;


ALTER FUNCTION "public"."update_segment_and_delete_audio"("p_id" bigint, "p_lang" "text", "new_text" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."update_segment_and_delete_audio"("p_id" bigint, "p_lang" "text", "new_text" "text", "dry_run" boolean DEFAULT true) RETURNS "text"
    LANGUAGE "plpgsql"
    AS $_$
DECLARE
  current_url text;
  filename text;
  segment_success boolean := false;
  audios_success boolean := false;
  storage_success boolean := false;
  result_text text;
  en_text text;
  p_lang_text text;
BEGIN
  IF dry_run THEN
    -- Fetch current texts
    BEGIN
      SELECT "en" INTO en_text FROM public."Segments" WHERE id = p_id;
    EXCEPTION
      WHEN OTHERS THEN
        en_text := NULL;
    END;

    BEGIN
      EXECUTE format('SELECT %I FROM public."Segments" WHERE id = $1', p_lang)
      INTO p_lang_text
      USING p_id;
    EXCEPTION
      WHEN OTHERS THEN
        p_lang_text := NULL;
    END;

    result_text := 'EN: ' || COALESCE(en_text, 'NULL') || E'\n' ||
                   p_lang || ': ' || COALESCE(p_lang_text, 'NULL') || E'\n' ||
                   'New: ' || new_text;
    RETURN result_text;
  END IF;

  -- Step 1: Retrieve URL from Audios table before updating
  BEGIN
    SELECT (hstore(t) -> p_lang) INTO current_url
    FROM public."Audios" t
    WHERE id = p_id;

    IF current_url IS NOT NULL THEN
      filename := split_part(current_url, '/', -1);
    END IF;
  EXCEPTION
    WHEN OTHERS THEN
      -- Silent fail for URL retrieval
  END;

  -- Step 2: Update the specified language column in Segments table with new text
  BEGIN
    EXECUTE format('UPDATE public."Segments" SET %I = $1 WHERE id = $2', p_lang)
    USING new_text, p_id;
    segment_success := true;
  EXCEPTION
    WHEN undefined_column THEN
      -- Silent fail for invalid column
    WHEN OTHERS THEN
      -- Silent fail
  END;

  -- Step 3: Set the specified language column to NULL in Audios table
  BEGIN
    EXECUTE format('UPDATE public."Audios" SET %I = NULL WHERE id = $1', p_lang)
    USING p_id;
    audios_success := true;
  EXCEPTION
    WHEN undefined_column THEN
      -- Silent fail for invalid column
    WHEN OTHERS THEN
      -- Silent fail
  END;

  -- Step 4: Delete from storage if URL was found
  BEGIN
    IF current_url IS NOT NULL THEN
      DELETE FROM storage.objects
      WHERE bucket_id = 'audios' AND name = filename;
      storage_success := true;
    END IF;
  EXCEPTION
    WHEN OTHERS THEN
      -- Silent fail
  END;

  -- Step 5: Construct result string
  result_text := 'Segment: ' || CASE WHEN segment_success THEN 'Success' ELSE 'Failed' END ||
                 ', Audios: ' || CASE WHEN audios_success THEN 'Success' ELSE 'Failed' END ||
                 ', Storage: ' || CASE WHEN storage_success THEN 'Success' ELSE 'Failed' END;

  RETURN result_text;
EXCEPTION
  WHEN OTHERS THEN
    RETURN 'Segment: ' || CASE WHEN segment_success THEN 'Success' ELSE 'Failed' END ||
           ', Audios: ' || CASE WHEN audios_success THEN 'Success' ELSE 'Failed' END ||
           ', Storage: ' || CASE WHEN storage_success THEN 'Success' ELSE 'Failed' END ||
           ', Error: ' || SQLERRM;
END;
$_$;


ALTER FUNCTION "public"."update_segment_and_delete_audio"("p_id" bigint, "p_lang" "text", "new_text" "text", "dry_run" boolean) OWNER TO "postgres";

SET default_tablespace = '';

SET default_table_access_method = "heap";


CREATE TABLE IF NOT EXISTS "public"."Audios" (
    "id" bigint NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "en" "text",
    "hi" "text",
    "pa" "text",
    "zh" "text",
    "ta" "text",
    "gu" "text",
    "dialogue_id" "text",
    "ml" "text",
    "ne" "text",
    "te" "text",
    "vi" "text",
    "es" "text",
    "bn" "text",
    "kn" "text",
    "mr" "text",
    "ur" "text",
    "ar" "text",
    "th" "text",
    "fil" "text",
    "ko" "text",
    "ja" "text",
    "fr" "text",
    "de" "text",
    "it" "text",
    "pt" "text",
    "ru" "text",
    "el" "text",
    "tr" "text",
    "fa" "text",
    "ro" "text",
    "bg" "text",
    "sr" "text",
    "hr" "text",
    "cs" "text",
    "pl" "text",
    "hu" "text",
    "nl" "text",
    "or" "text",
    "bs" "text",
    "my" "text",
    "yue" "text",
    "dz" "text",
    "fi" "text",
    "ig" "text",
    "km" "text",
    "mk" "text",
    "ms" "text",
    "ps" "text",
    "si" "text",
    "so" "text",
    "sw" "text",
    "uk" "text",
    "yo" "text",
    "id-ID" "text"
);


ALTER TABLE "public"."Audios" OWNER TO "postgres";


COMMENT ON TABLE "public"."Audios" IS 'This is a duplicate of Segments';



CREATE TABLE IF NOT EXISTS "public"."Backup" (
    "id" bigint NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "json" "jsonb"
);


ALTER TABLE "public"."Backup" OWNER TO "postgres";


ALTER TABLE "public"."Backup" ALTER COLUMN "id" ADD GENERATED BY DEFAULT AS IDENTITY (
    SEQUENCE NAME "public"."Backup_id_seq"
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);



CREATE TABLE IF NOT EXISTS "public"."Dialogues" (
    "id" bigint NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "scenario" "text",
    "last_active" "date",
    "occurrences" bigint,
    "title" "text",
    "en_gender" boolean,
    "lote_gender" boolean,
    "tag" "text" DEFAULT 'Recent'::"text",
    "difficulty" "text" DEFAULT 'EASY'::"text"
);


ALTER TABLE "public"."Dialogues" OWNER TO "postgres";


ALTER TABLE "public"."Dialogues" ALTER COLUMN "id" ADD GENERATED BY DEFAULT AS IDENTITY (
    SEQUENCE NAME "public"."Dialogue_id_seq"
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);



CREATE TABLE IF NOT EXISTS "public"."Feedbacks" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "user_id" "uuid",
    "email" "text" NOT NULL,
    "exam_date" "text",
    "result_date" timestamp with time zone,
    "overall_marks" real NOT NULL,
    "review" "text",
    "dialogue_1_marks" real,
    "dialogue_2_marks" real,
    "screenshot_url" "text",
    "display_name" "text",
    "is_display" boolean DEFAULT false,
    "post_url" "text"
);


ALTER TABLE "public"."Feedbacks" OWNER TO "postgres";


COMMENT ON TABLE "public"."Feedbacks" IS 'This is a duplicate of payments';



CREATE TABLE IF NOT EXISTS "public"."Issues" (
    "id" bigint NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "dialogue_id" bigint,
    "segment_id" bigint,
    "issue" "text",
    "Status" "text",
    "email" "text",
    "meta" "text"
);


ALTER TABLE "public"."Issues" OWNER TO "postgres";


COMMENT ON COLUMN "public"."Issues"."Status" IS 'Ok';



ALTER TABLE "public"."Issues" ALTER COLUMN "id" ADD GENERATED BY DEFAULT AS IDENTITY (
    SEQUENCE NAME "public"."Issues_id_seq"
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);



CREATE TABLE IF NOT EXISTS "public"."Segments" (
    "id" bigint NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "dialogue_id" bigint,
    "en" "text",
    "hi" "text",
    "is_en" boolean,
    "pa" "text",
    "zh" "text",
    "ta" "text",
    "gu" "text",
    "ml" "text",
    "ne" "text",
    "te" "text",
    "bn" "text",
    "vi" "text",
    "es" "text",
    "kn" "text",
    "mr" "text",
    "ur" "text",
    "ar" "text",
    "th" "text",
    "fil" "text",
    "ko" "text",
    "ja" "text",
    "fr" "text",
    "de" "text",
    "it" "text",
    "pt" "text",
    "ru" "text",
    "el" "text",
    "tr" "text",
    "fa" "text",
    "ro" "text",
    "bg" "text",
    "sr" "text",
    "hr" "text",
    "cs" "text",
    "pl" "text",
    "hu" "text",
    "nl" "text",
    "or" "text",
    "bs" "text",
    "my" "text",
    "yue" "text",
    "dz" "text",
    "fi" "text",
    "ig" "text",
    "km" "text",
    "mk" "text",
    "ms" "text",
    "ps" "text",
    "si" "text",
    "so" "text",
    "sw" "text",
    "uk" "text",
    "yo" "text",
    "id-ID" "text"
);


ALTER TABLE "public"."Segments" OWNER TO "postgres";


COMMENT ON COLUMN "public"."Segments"."id-ID" IS 'Indonesian';



ALTER TABLE "public"."Audios" ALTER COLUMN "id" ADD GENERATED BY DEFAULT AS IDENTITY (
    SEQUENCE NAME "public"."Segments_duplicate_id_seq"
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);



ALTER TABLE "public"."Segments" ALTER COLUMN "id" ADD GENERATED BY DEFAULT AS IDENTITY (
    SEQUENCE NAME "public"."Segments_id_seq"
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);



CREATE TABLE IF NOT EXISTS "public"."Vocab" (
    "id" bigint NOT NULL,
    "dialogue_id" bigint,
    "segment_id" bigint,
    "difficulty" "text",
    "category" "text",
    "tag" "text",
    "en" "text",
    "hi" "text",
    "pa" "text",
    "zh" "text",
    "ta" "text",
    "gu" "text",
    "ml" "text",
    "ne" "text",
    "te" "text",
    "bn" "text",
    "vi" "text",
    "es" "text",
    "kn" "text",
    "mr" "text",
    "ur" "text",
    "ar" "text",
    "th" "text",
    "fil" "text",
    "ko" "text",
    "ja" "text",
    "fr" "text",
    "de" "text",
    "it" "text",
    "pt" "text",
    "ru" "text",
    "el" "text",
    "tr" "text",
    "fa" "text",
    "ro" "text",
    "bg" "text",
    "sr" "text",
    "hr" "text",
    "sk" "text",
    "cs" "text",
    "pl" "text",
    "hu" "text",
    "sv" "text",
    "da" "text",
    "nl" "text",
    "ca" "text",
    "or" "text",
    "id-ID" "text"
);


ALTER TABLE "public"."Vocab" OWNER TO "postgres";


CREATE OR REPLACE VIEW "public"."dialogues_public" WITH ("security_invoker"='on') AS
 SELECT "Dialogues"."id" AS "dialogue_id",
    "Dialogues"."title",
    "Dialogues"."scenario",
    "Dialogues"."difficulty",
        CASE
            WHEN ("Dialogues"."last_active" >= (CURRENT_DATE - '6 days'::interval)) THEN 'New'::"text"
            WHEN ("Dialogues"."tag" = 'New'::"text") THEN 'Common'::"text"
            ELSE "Dialogues"."tag"
        END AS "tag",
    "Dialogues"."id" AS "sort_id",
    "Dialogues"."last_active",
    "Dialogues"."en_gender",
    "Dialogues"."lote_gender"
   FROM "public"."Dialogues"
  ORDER BY "Dialogues"."last_active" DESC NULLS LAST;


ALTER TABLE "public"."dialogues_public" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."user_data" (
    "id" "uuid" NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "lang" "text",
    "display_name" "text",
    "email" "text",
    "updated_at" "text",
    "phone_number" "text",
    "exam_date" "date",
    "practiced" bigint,
    "avatar_url" "text",
    "last_used_at" timestamp with time zone,
    "usage_count" bigint,
    "remaining_count" bigint DEFAULT 5,
    "is_premium" boolean DEFAULT false NOT NULL,
    "payment_id" "uuid"
);


ALTER TABLE "public"."user_data" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."user_dialogue_practice" (
    "user_id" "uuid" NOT NULL,
    "dialogue_id" bigint NOT NULL,
    "practiced_count" bigint DEFAULT 0,
    "score" double precision
);


ALTER TABLE "public"."user_dialogue_practice" OWNER TO "postgres";


CREATE OR REPLACE VIEW "public"."dialogues_with_practiced_count_all_users" WITH ("security_invoker"='on') AS
 SELECT "d"."id" AS "dialogue_id",
    "d"."title",
    "d"."scenario",
    "d"."last_active",
    "d"."occurrences",
    "d"."en_gender",
    "d"."lote_gender",
    "u"."id" AS "user_id",
    COALESCE("udp"."practiced_count", (0)::bigint) AS "practiced",
        CASE
            WHEN ("d"."last_active" >= (CURRENT_DATE - '6 days'::interval)) THEN 'New'::"text"
            WHEN ("d"."tag" = 'New'::"text") THEN 'Common'::"text"
            ELSE "d"."tag"
        END AS "tag",
    "row_number"() OVER (PARTITION BY "u"."id" ORDER BY "d"."last_active" DESC NULLS LAST) AS "sort_id",
    "d"."difficulty"
   FROM (("public"."Dialogues" "d"
     CROSS JOIN "public"."user_data" "u")
     LEFT JOIN "public"."user_dialogue_practice" "udp" ON ((("d"."id" = "udp"."dialogue_id") AND ("u"."id" = "udp"."user_id"))));


ALTER TABLE "public"."dialogues_with_practiced_count_all_users" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."entitlements" (
    "user_id" "uuid" NOT NULL,
    "plan_level" "text" DEFAULT 'free'::"text" NOT NULL,
    "plan_expires_at" timestamp with time zone,
    "mocks_total" integer DEFAULT 0 NOT NULL,
    "mocks_remaining" integer DEFAULT 0 NOT NULL,
    "vocab_active" boolean DEFAULT false NOT NULL,
    "vocab_expires_at" timestamp with time zone,
    "eval_total" integer DEFAULT 5 NOT NULL,
    "eval_remaining" integer DEFAULT 5 NOT NULL,
    "eval_used_date" "date",
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "updated_at" timestamp with time zone DEFAULT "now"() NOT NULL
);


ALTER TABLE "public"."entitlements" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."mock_tests" (
    "id" bigint NOT NULL,
    "name" "text" NOT NULL,
    "description" "text",
    "dialogue_1_id" bigint NOT NULL,
    "dialogue_2_id" bigint NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "updated_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "user-id" "uuid",
    "score" double precision,
    "result" "text"
);


ALTER TABLE "public"."mock_tests" OWNER TO "postgres";


CREATE SEQUENCE IF NOT EXISTS "public"."mock_tests_id_seq"
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER TABLE "public"."mock_tests_id_seq" OWNER TO "postgres";


ALTER SEQUENCE "public"."mock_tests_id_seq" OWNED BY "public"."mock_tests"."id";



CREATE OR REPLACE VIEW "public"."newdialogues_with_practiced_count_all_users" WITH ("security_invoker"='on') AS
 SELECT "d"."id" AS "dialogue_id",
    "d"."title",
    "d"."scenario",
    "d"."last_active",
    "d"."occurrences",
    "d"."en_gender",
    "d"."lote_gender",
    "u"."id" AS "user_id",
    COALESCE("udp"."practiced_count", (0)::bigint) AS "practiced",
        CASE
            WHEN ("d"."last_active" >= (CURRENT_DATE - '1 mon'::interval)) THEN 'New'::"text"
            ELSE "d"."tag"
        END AS "tag",
    "row_number"() OVER (PARTITION BY "u"."id" ORDER BY "d"."last_active" DESC NULLS LAST) AS "sort_id",
    "d"."difficulty"
   FROM (("public"."Dialogues" "d"
     CROSS JOIN "public"."user_data" "u")
     LEFT JOIN "public"."user_dialogue_practice" "udp" ON ((("d"."id" = "udp"."dialogue_id") AND ("u"."id" = "udp"."user_id"))));


ALTER TABLE "public"."newdialogues_with_practiced_count_all_users" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."payments" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "user_id" "uuid" NOT NULL,
    "email" "text" NOT NULL,
    "razorpay_order_id" "text",
    "razorpay_payment_id" "text",
    "amount" integer NOT NULL,
    "currency" "text" DEFAULT 'INR'::"text" NOT NULL,
    "status" "text" DEFAULT 'pending'::"text" NOT NULL,
    "updated_at" timestamp with time zone,
    "razorpay_payment_link_id" "text",
    "valid_till" timestamp with time zone,
    "product_code" "text",
    "meta" "jsonb"
);


ALTER TABLE "public"."payments" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."promo_users" (
    "email" "text" NOT NULL,
    "user_id" "uuid",
    "promo_expires_at" timestamp with time zone,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "updated_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "duration" bigint DEFAULT '30'::bigint
);


ALTER TABLE "public"."promo_users" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."prompts" (
    "id" bigint NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "prompt" "text",
    "is_active" boolean DEFAULT false,
    "desc" "text",
    "model" "public"."ai_model",
    "temperature" real DEFAULT '0.1'::real,
    "target" "text"
);


ALTER TABLE "public"."prompts" OWNER TO "postgres";


ALTER TABLE "public"."prompts" ALTER COLUMN "id" ADD GENERATED BY DEFAULT AS IDENTITY (
    SEQUENCE NAME "public"."prompts_id_seq"
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);



CREATE TABLE IF NOT EXISTS "public"."results" (
    "id" bigint NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "mock_id" bigint,
    "dialogue_id" bigint,
    "evaluation_result" "text",
    "score" double precision,
    "segment_id" bigint NOT NULL,
    "user_id" "uuid" DEFAULT "auth"."uid"() NOT NULL,
    "speech" "bytea"
);


ALTER TABLE "public"."results" OWNER TO "postgres";


ALTER TABLE "public"."results" ALTER COLUMN "id" ADD GENERATED BY DEFAULT AS IDENTITY (
    SEQUENCE NAME "public"."results_id_seq"
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);



CREATE TABLE IF NOT EXISTS "public"."testimonials" (
    "id" bigint NOT NULL,
    "created_at" timestamp with time zone DEFAULT "timezone"('utc'::"text", "now"()) NOT NULL,
    "title" "text" NOT NULL,
    "description" "text" NOT NULL,
    "screenshot_url" "text",
    "post_link" "text"
);


ALTER TABLE "public"."testimonials" OWNER TO "postgres";


ALTER TABLE "public"."testimonials" ALTER COLUMN "id" ADD GENERATED BY DEFAULT AS IDENTITY (
    SEQUENCE NAME "public"."testimonials_id_seq"
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);



CREATE OR REPLACE VIEW "public"."user_billing_overview" AS
 SELECT "u"."id" AS "user_id",
    "u"."email",
    "ud"."is_premium" AS "is_premium_user_data",
    COALESCE((EXISTS ( SELECT 1
           FROM "public"."payments" "p"
          WHERE (("p"."user_id" = "u"."id") AND ("p"."status" = 'paid'::"text") AND (("p"."valid_till" IS NULL) OR ("p"."valid_till" > "now"()))))), false) AS "is_premium"
   FROM ("auth"."users" "u"
     LEFT JOIN "public"."user_data" "ud" ON (("ud"."id" = "u"."id")));


ALTER TABLE "public"."user_billing_overview" OWNER TO "postgres";


CREATE OR REPLACE VIEW "public"."user_info" WITH ("security_invoker"='on') AS
 WITH "practiced_agg" AS (
         SELECT "udp"."user_id",
            ("sum"("udp"."practiced_count"))::bigint AS "practiced_count"
           FROM "public"."user_dialogue_practice" "udp"
          GROUP BY "udp"."user_id"
        ), "last_mock_score" AS (
         SELECT "mt"."user-id" AS "user_id",
            "mt"."score",
            "mt"."created_at",
            "row_number"() OVER (PARTITION BY "mt"."user-id" ORDER BY "mt"."created_at" DESC, "mt"."id" DESC) AS "rn"
           FROM "public"."mock_tests" "mt"
        )
 SELECT "u"."id" AS "user_id",
    COALESCE(NULLIF("u"."practiced", 0), "pa"."practiced_count", (0)::bigint) AS "practiced",
    (COALESCE("e"."eval_remaining", 0))::bigint AS "eval_remaining",
    COALESCE("lms"."score", (0)::double precision) AS "score",
    "e"."plan_level",
    "e"."plan_expires_at",
    "u"."lang"
   FROM ((("public"."user_data" "u"
     LEFT JOIN "practiced_agg" "pa" ON (("pa"."user_id" = "u"."id")))
     LEFT JOIN "last_mock_score" "lms" ON ((("lms"."user_id" = "u"."id") AND ("lms"."rn" = 1))))
     LEFT JOIN "public"."entitlements" "e" ON (("e"."user_id" = "u"."id")));


ALTER TABLE "public"."user_info" OWNER TO "postgres";


CREATE OR REPLACE VIEW "public"."user_overview" AS
 SELECT "u"."id" AS "user_id",
    "u"."email" AS "auth_email",
    "ud"."id",
    "ud"."created_at",
    "ud"."lang",
    "ud"."display_name",
    "ud"."email",
    "ud"."updated_at",
    "ud"."phone_number",
    "ud"."exam_date",
    "ud"."practiced",
    "ud"."avatar_url",
    "ud"."last_used_at",
    "ud"."usage_count",
    "ud"."remaining_count",
    "ud"."is_premium",
    "ud"."payment_id",
    "e"."plan_level",
    "e"."plan_expires_at",
    "e"."mocks_total",
    "e"."mocks_remaining",
    "e"."vocab_active",
    "e"."vocab_expires_at",
    "e"."eval_total",
    "e"."eval_remaining",
    "e"."eval_used_date",
    "e"."created_at" AS "entitlements_created_at",
    "e"."updated_at" AS "entitlements_updated_at",
    "pu"."promo_expires_at",
    "pu"."created_at" AS "promo_created_at",
    "pu"."updated_at" AS "promo_updated_at",
    "p_latest"."id" AS "latest_payment_id",
    "p_latest"."created_at" AS "latest_payment_created_at",
    "p_latest"."amount" AS "latest_payment_amount",
    "p_latest"."currency" AS "latest_payment_currency",
    "p_latest"."status" AS "latest_payment_status",
    "p_latest"."valid_till" AS "latest_payment_valid_till",
    "p_latest"."product_code" AS "latest_payment_product_code"
   FROM (((("auth"."users" "u"
     LEFT JOIN "public"."user_data" "ud" ON (("ud"."id" = "u"."id")))
     LEFT JOIN "public"."entitlements" "e" ON (("e"."user_id" = "u"."id")))
     LEFT JOIN "public"."promo_users" "pu" ON (("pu"."user_id" = "u"."id")))
     LEFT JOIN LATERAL ( SELECT "p"."id",
            "p"."created_at",
            "p"."user_id",
            "p"."email",
            "p"."razorpay_order_id",
            "p"."razorpay_payment_id",
            "p"."amount",
            "p"."currency",
            "p"."status",
            "p"."updated_at",
            "p"."razorpay_payment_link_id",
            "p"."valid_till",
            "p"."product_code",
            "p"."meta"
           FROM "public"."payments" "p"
          WHERE ("p"."user_id" = "u"."id")
          ORDER BY COALESCE("p"."updated_at", "p"."created_at") DESC
         LIMIT 1) "p_latest" ON (true));


ALTER TABLE "public"."user_overview" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."user_requests" (
    "id" bigint NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "senario" "text",
    "lang" "text",
    "feature" "text",
    "bug" "text",
    "status" "text",
    "difficulty" "text"
);


ALTER TABLE "public"."user_requests" OWNER TO "postgres";


ALTER TABLE "public"."user_requests" ALTER COLUMN "id" ADD GENERATED BY DEFAULT AS IDENTITY (
    SEQUENCE NAME "public"."user_requests_id_seq"
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);



CREATE OR REPLACE VIEW "public"."user_with_payments" WITH ("security_invoker"='true') AS
 SELECT "ud"."id",
    "ud"."created_at",
    "ud"."lang",
    "ud"."display_name",
    "ud"."email",
    "ud"."updated_at",
    "ud"."phone_number",
    "ud"."exam_date",
    "ud"."practiced",
    "ud"."avatar_url",
    "ud"."last_used_at",
    "ud"."usage_count",
    "ud"."remaining_count",
    "ud"."is_premium",
    "ud"."payment_id",
    "p"."valid_till" AS "payment_valid_till",
    "p"."updated_at" AS "payment_updated_at",
    "p"."status" AS "payment_status"
   FROM ("public"."user_data" "ud"
     LEFT JOIN "public"."payments" "p" ON (("ud"."payment_id" = "p"."id")));


ALTER TABLE "public"."user_with_payments" OWNER TO "postgres";


CREATE OR REPLACE VIEW "public"."user_with_payments_and_practiced" WITH ("security_invoker"='on') AS
 SELECT "ud"."id",
    "ud"."created_at",
    "ud"."lang",
    "ud"."display_name",
    "ud"."email",
    "ud"."updated_at",
    "ud"."phone_number",
    "ud"."exam_date",
    COALESCE("s"."practiced", (0)::bigint) AS "practiced",
    "ud"."avatar_url",
    "ud"."last_used_at",
    "ud"."usage_count",
    "ud"."remaining_count",
    "ud"."is_premium",
    "ud"."payment_id",
    "p"."valid_till" AS "payment_valid_till",
    "p"."updated_at" AS "payment_updated_at",
    "p"."status" AS "payment_status"
   FROM (("public"."user_data" "ud"
     LEFT JOIN ( SELECT "user_dialogue_practice"."user_id",
            ("sum"("user_dialogue_practice"."practiced_count"))::bigint AS "practiced"
           FROM "public"."user_dialogue_practice"
          GROUP BY "user_dialogue_practice"."user_id") "s" ON (("s"."user_id" = "ud"."id")))
     LEFT JOIN "public"."payments" "p" ON (("ud"."payment_id" = "p"."id")));


ALTER TABLE "public"."user_with_payments_and_practiced" OWNER TO "postgres";


ALTER TABLE "public"."Vocab" ALTER COLUMN "id" ADD GENERATED BY DEFAULT AS IDENTITY (
    SEQUENCE NAME "public"."vocab_id_seq"
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);



CREATE TABLE IF NOT EXISTS "public"."voices" (
    "id" bigint NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "lang" "text" NOT NULL,
    "female" "text",
    "male" "text",
    "service" "text" DEFAULT 'GOOGLE'::"text",
    "language_code" "text"
);


ALTER TABLE "public"."voices" OWNER TO "postgres";


ALTER TABLE "public"."voices" ALTER COLUMN "id" ADD GENERATED BY DEFAULT AS IDENTITY (
    SEQUENCE NAME "public"."voices_id_seq"
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);



ALTER TABLE ONLY "public"."mock_tests" ALTER COLUMN "id" SET DEFAULT "nextval"('"public"."mock_tests_id_seq"'::"regclass");



ALTER TABLE ONLY "public"."Dialogues"
    ADD CONSTRAINT "Dialogue_pkey" PRIMARY KEY ("id");



CREATE MATERIALIZED VIEW "public"."search_dialogues_matview" AS
 SELECT "d"."id",
    "d"."created_at",
    "d"."scenario",
    "d"."last_active",
    "d"."occurrences",
    "d"."title",
    "d"."en_gender",
    "d"."lote_gender",
    "d"."tag",
    "d"."difficulty",
    "to_tsvector"('"simple"'::"regconfig", "string_agg"(((((((((((((((((((((((((((((((((((((((((((((((((((((((((((((((((((((((((((((((((((((((((((((((((((((((COALESCE("s"."en", ''::"text") || ' '::"text") || COALESCE("s"."hi", ''::"text")) || ' '::"text") || COALESCE("s"."pa", ''::"text")) || ' '::"text") || COALESCE("s"."zh", ''::"text")) || ' '::"text") || COALESCE("s"."ta", ''::"text")) || ' '::"text") || COALESCE("s"."gu", ''::"text")) || ' '::"text") || COALESCE("s"."ml", ''::"text")) || ' '::"text") || COALESCE("s"."ne", ''::"text")) || ' '::"text") || COALESCE("s"."te", ''::"text")) || ' '::"text") || COALESCE("s"."bn", ''::"text")) || ' '::"text") || COALESCE("s"."vi", ''::"text")) || ' '::"text") || COALESCE("s"."es", ''::"text")) || ' '::"text") || COALESCE("s"."kn", ''::"text")) || ' '::"text") || COALESCE("s"."mr", ''::"text")) || ' '::"text") || COALESCE("s"."ur", ''::"text")) || ' '::"text") || COALESCE("s"."ar", ''::"text")) || ' '::"text") || COALESCE("s"."th", ''::"text")) || ' '::"text") || COALESCE("s"."fil", ''::"text")) || ' '::"text") || COALESCE("s"."ko", ''::"text")) || ' '::"text") || COALESCE("s"."ja", ''::"text")) || ' '::"text") || COALESCE("s"."fr", ''::"text")) || ' '::"text") || COALESCE("s"."de", ''::"text")) || ' '::"text") || COALESCE("s"."it", ''::"text")) || ' '::"text") || COALESCE("s"."pt", ''::"text")) || ' '::"text") || COALESCE("s"."ru", ''::"text")) || ' '::"text") || COALESCE("s"."el", ''::"text")) || ' '::"text") || COALESCE("s"."tr", ''::"text")) || ' '::"text") || COALESCE("s"."fa", ''::"text")) || ' '::"text") || COALESCE("s"."ro", ''::"text")) || ' '::"text") || COALESCE("s"."bg", ''::"text")) || ' '::"text") || COALESCE("s"."sr", ''::"text")) || ' '::"text") || COALESCE("s"."hr", ''::"text")) || ' '::"text") || COALESCE("s"."cs", ''::"text")) || ' '::"text") || COALESCE("s"."pl", ''::"text")) || ' '::"text") || COALESCE("s"."hu", ''::"text")) || ' '::"text") || COALESCE("s"."nl", ''::"text")) || ' '::"text") || COALESCE("s"."or", ''::"text")) || ' '::"text") || COALESCE("s"."bs", ''::"text")) || ' '::"text") || COALESCE("s"."my", ''::"text")) || ' '::"text") || COALESCE("s"."yue", ''::"text")) || ' '::"text") || COALESCE("s"."dz", ''::"text")) || ' '::"text") || COALESCE("s"."fi", ''::"text")) || ' '::"text") || COALESCE("s"."ig", ''::"text")) || ' '::"text") || COALESCE("s"."km", ''::"text")) || ' '::"text") || COALESCE("s"."mk", ''::"text")) || ' '::"text") || COALESCE("s"."ms", ''::"text")) || ' '::"text") || COALESCE("s"."ps", ''::"text")) || ' '::"text") || COALESCE("s"."si", ''::"text")) || ' '::"text") || COALESCE("s"."so", ''::"text")) || ' '::"text") || COALESCE("s"."sw", ''::"text")) || ' '::"text") || COALESCE("s"."uk", ''::"text")) || ' '::"text") || COALESCE("s"."yo", ''::"text")), ' '::"text")) AS "search_vector"
   FROM ("public"."Dialogues" "d"
     JOIN "public"."Segments" "s" ON (("s"."dialogue_id" = "d"."id")))
  GROUP BY "d"."id"
  WITH NO DATA;


ALTER TABLE "public"."search_dialogues_matview" OWNER TO "postgres";


ALTER TABLE ONLY "public"."Backup"
    ADD CONSTRAINT "Backup_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."Feedbacks"
    ADD CONSTRAINT "Feedbacks_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."Issues"
    ADD CONSTRAINT "Issues_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."Audios"
    ADD CONSTRAINT "Segments_duplicate_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."Segments"
    ADD CONSTRAINT "Segments_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."entitlements"
    ADD CONSTRAINT "entitlements_pkey" PRIMARY KEY ("user_id");



ALTER TABLE ONLY "public"."mock_tests"
    ADD CONSTRAINT "mock_tests_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."payments"
    ADD CONSTRAINT "payments_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."promo_users"
    ADD CONSTRAINT "promo_users_pkey" PRIMARY KEY ("email");



ALTER TABLE ONLY "public"."prompts"
    ADD CONSTRAINT "prompts_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."prompts"
    ADD CONSTRAINT "prompts_target_key" UNIQUE ("target");



ALTER TABLE ONLY "public"."results"
    ADD CONSTRAINT "results_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."testimonials"
    ADD CONSTRAINT "testimonials_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."user_data"
    ADD CONSTRAINT "user_data_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."user_dialogue_practice"
    ADD CONSTRAINT "user_dialogue_practice_pkey" PRIMARY KEY ("user_id", "dialogue_id");



ALTER TABLE ONLY "public"."user_requests"
    ADD CONSTRAINT "user_requests_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."Vocab"
    ADD CONSTRAINT "vocab_en_unique" UNIQUE ("en");



ALTER TABLE ONLY "public"."Vocab"
    ADD CONSTRAINT "vocab_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."voices"
    ADD CONSTRAINT "voices_pkey" PRIMARY KEY ("lang");



CREATE INDEX "idx_promo_users_promo_expires_at" ON "public"."promo_users" USING "btree" ("promo_expires_at");



CREATE INDEX "idx_promo_users_user_id" ON "public"."promo_users" USING "btree" ("user_id");



CREATE INDEX "idx_search_vector_matview" ON "public"."search_dialogues_matview" USING "gin" ("search_vector");



CREATE INDEX "idx_user_dialogue_practice_user" ON "public"."user_dialogue_practice" USING "btree" ("user_id");



CREATE UNIQUE INDEX "unique_active_prompt" ON "public"."prompts" USING "btree" ("is_active") WHERE ("is_active" = true);



CREATE OR REPLACE TRIGGER "fill_entitlements_on_user_data_insert" AFTER INSERT ON "public"."user_data" FOR EACH ROW EXECUTE FUNCTION "public"."entitlements_for_user"();



CREATE OR REPLACE TRIGGER "promo_users_normalize_email" BEFORE INSERT OR UPDATE ON "public"."promo_users" FOR EACH ROW EXECUTE FUNCTION "public"."normalize_email"();



CREATE OR REPLACE TRIGGER "promo_users_set_updated_at" BEFORE UPDATE ON "public"."promo_users" FOR EACH ROW EXECUTE FUNCTION "public"."set_updated_at"();



CREATE OR REPLACE TRIGGER "trg_results_update_mock_avg" AFTER INSERT OR DELETE OR UPDATE ON "public"."results" FOR EACH ROW EXECUTE FUNCTION "public"."trg_results_update_mock_avg_fn"();



CREATE OR REPLACE TRIGGER "user_data_insert_upgrade_promo_user" AFTER INSERT ON "public"."user_data" FOR EACH ROW EXECUTE FUNCTION "supabase_functions"."http_request"('https://vwmpzymlubgfsnmndyfe.supabase.co/functions/v1/upgrade_promo_user', 'POST', '{"Content-type":"application/json","Authorization":"Bearer eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6InZ3bXB6eW1sdWJnZnNubW5keWZlIiwicm9sZSI6InNlcnZpY2Vfcm9sZSIsImlhdCI6MTc0NDEzMjIyMSwiZXhwIjoyMDU5NzA4MjIxfQ.ebjzbgcICSh_xSXQZ5QER7f0g9BWKHfAIjQ9ArIdka4"}', '{}', '5000');



ALTER TABLE ONLY "public"."Audios"
    ADD CONSTRAINT "Audios_id_fkey" FOREIGN KEY ("id") REFERENCES "public"."Segments"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."Backup"
    ADD CONSTRAINT "Backup_id_fkey" FOREIGN KEY ("id") REFERENCES "public"."Dialogues"("id") ON UPDATE CASCADE ON DELETE CASCADE;



ALTER TABLE ONLY "public"."Feedbacks"
    ADD CONSTRAINT "Feedbacks_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "auth"."users"("id") ON UPDATE CASCADE ON DELETE CASCADE;



ALTER TABLE ONLY "public"."Issues"
    ADD CONSTRAINT "Issues_segment_id_fkey" FOREIGN KEY ("segment_id") REFERENCES "public"."Segments"("id");



ALTER TABLE ONLY "public"."Segments"
    ADD CONSTRAINT "Segments_dialogue_id_fkey" FOREIGN KEY ("dialogue_id") REFERENCES "public"."Dialogues"("id") ON UPDATE CASCADE ON DELETE CASCADE;



ALTER TABLE ONLY "public"."entitlements"
    ADD CONSTRAINT "entitlements_user_data_fkey" FOREIGN KEY ("user_id") REFERENCES "public"."user_data"("id") ON UPDATE CASCADE ON DELETE CASCADE;



ALTER TABLE ONLY "public"."entitlements"
    ADD CONSTRAINT "entitlements_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "auth"."users"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."mock_tests"
    ADD CONSTRAINT "mock_tests_dialogue_1_fk" FOREIGN KEY ("dialogue_1_id") REFERENCES "public"."Dialogues"("id") ON DELETE RESTRICT;



ALTER TABLE ONLY "public"."mock_tests"
    ADD CONSTRAINT "mock_tests_dialogue_2_fk" FOREIGN KEY ("dialogue_2_id") REFERENCES "public"."Dialogues"("id") ON DELETE RESTRICT;



ALTER TABLE ONLY "public"."mock_tests"
    ADD CONSTRAINT "mock_tests_user-id_fkey" FOREIGN KEY ("user-id") REFERENCES "public"."user_data"("id") ON UPDATE CASCADE ON DELETE CASCADE;



ALTER TABLE ONLY "public"."payments"
    ADD CONSTRAINT "payments_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "auth"."users"("id") ON UPDATE CASCADE ON DELETE CASCADE;



ALTER TABLE ONLY "public"."promo_users"
    ADD CONSTRAINT "promo_users_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "auth"."users"("id") ON DELETE SET NULL;



ALTER TABLE ONLY "public"."results"
    ADD CONSTRAINT "results_dialogue_id_fkey" FOREIGN KEY ("dialogue_id") REFERENCES "public"."Dialogues"("id");



ALTER TABLE ONLY "public"."results"
    ADD CONSTRAINT "results_mock_id_fkey" FOREIGN KEY ("mock_id") REFERENCES "public"."mock_tests"("id");



ALTER TABLE ONLY "public"."results"
    ADD CONSTRAINT "results_segment_id_fkey" FOREIGN KEY ("segment_id") REFERENCES "public"."Segments"("id");



ALTER TABLE ONLY "public"."user_data"
    ADD CONSTRAINT "user_data_id_fkey" FOREIGN KEY ("id") REFERENCES "auth"."users"("id") ON UPDATE CASCADE ON DELETE CASCADE;



ALTER TABLE ONLY "public"."user_data"
    ADD CONSTRAINT "user_data_payment_id_fkey" FOREIGN KEY ("payment_id") REFERENCES "public"."payments"("id") ON UPDATE CASCADE ON DELETE SET NULL;



ALTER TABLE ONLY "public"."user_dialogue_practice"
    ADD CONSTRAINT "user_dialogue_practice_dialogue_id_fkey" FOREIGN KEY ("dialogue_id") REFERENCES "public"."Dialogues"("id") ON UPDATE CASCADE ON DELETE CASCADE;



ALTER TABLE ONLY "public"."user_dialogue_practice"
    ADD CONSTRAINT "user_dialogue_practice_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "auth"."users"("id") ON UPDATE CASCADE ON DELETE CASCADE;



CREATE POLICY "Allow anonymous select on testimonials" ON "public"."testimonials" FOR SELECT USING (true);



CREATE POLICY "Allow authenticated users to delete Backup" ON "public"."Backup" FOR DELETE TO "authenticated" USING (true);



CREATE POLICY "Allow authenticated users to delete Dialogues" ON "public"."Dialogues" FOR DELETE TO "authenticated" USING (true);



CREATE POLICY "Allow authenticated users to delete Issues" ON "public"."Issues" FOR DELETE TO "authenticated" USING (true);



CREATE POLICY "Allow authenticated users to delete Segments" ON "public"."Segments" FOR DELETE TO "authenticated" USING (true);



CREATE POLICY "Allow authenticated users to delete requests" ON "public"."user_requests" FOR DELETE TO "authenticated" USING (true);



CREATE POLICY "Allow authenticated users to insert Backup" ON "public"."Backup" FOR INSERT TO "authenticated" WITH CHECK (true);



CREATE POLICY "Allow authenticated users to insert Dialogues" ON "public"."Dialogues" FOR INSERT TO "authenticated" WITH CHECK (true);



CREATE POLICY "Allow authenticated users to insert Issues" ON "public"."Issues" FOR INSERT TO "authenticated" WITH CHECK (true);



CREATE POLICY "Allow authenticated users to insert Segments" ON "public"."Segments" FOR INSERT TO "authenticated" WITH CHECK (true);



CREATE POLICY "Allow authenticated users to read Backup" ON "public"."Backup" FOR SELECT TO "authenticated" USING (true);



CREATE POLICY "Allow authenticated users to read Issues" ON "public"."Issues" FOR SELECT TO "authenticated" USING (true);



CREATE POLICY "Allow authenticated users to read Segments" ON "public"."Segments" FOR SELECT TO "authenticated" USING (true);



CREATE POLICY "Allow authenticated users to read requests" ON "public"."user_requests" FOR SELECT TO "authenticated" USING (true);



CREATE POLICY "Allow authenticated users to select Dialogues" ON "public"."Dialogues" FOR SELECT TO "authenticated" USING (true);



CREATE POLICY "Allow authenticated users to update Backup" ON "public"."Backup" FOR UPDATE TO "authenticated" USING (true) WITH CHECK (true);



CREATE POLICY "Allow authenticated users to update Dialogues" ON "public"."Dialogues" FOR UPDATE TO "authenticated" USING (true) WITH CHECK (true);



CREATE POLICY "Allow authenticated users to update Issues" ON "public"."Issues" FOR UPDATE TO "authenticated" USING (true) WITH CHECK (true);



CREATE POLICY "Allow authenticated users to update Segments" ON "public"."Segments" FOR UPDATE TO "authenticated" USING (true) WITH CHECK (true);



CREATE POLICY "Allow authenticated users to update requests" ON "public"."user_requests" FOR UPDATE TO "authenticated" USING (true) WITH CHECK (true);



CREATE POLICY "Allow read for all" ON "public"."Vocab" FOR SELECT USING (true);



CREATE POLICY "Allow service_role and authenticated users to delete Audios" ON "public"."Audios" FOR DELETE TO "authenticated", "service_role" USING (true);



CREATE POLICY "Allow service_role and authenticated users to insert Audios" ON "public"."Audios" FOR INSERT TO "authenticated", "service_role" WITH CHECK (true);



CREATE POLICY "Allow service_role and authenticated users to read Audios" ON "public"."Audios" FOR SELECT TO "authenticated", "service_role" USING (true);



CREATE POLICY "Allow service_role and authenticated users to update Audios" ON "public"."Audios" FOR UPDATE TO "authenticated", "service_role" USING (true) WITH CHECK (true);



ALTER TABLE "public"."Audios" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "Authenticated can read mock tests" ON "public"."mock_tests" FOR SELECT TO "authenticated" USING (true);



CREATE POLICY "Authenticated users can insert feedback" ON "public"."Feedbacks" FOR INSERT TO "authenticated" WITH CHECK (true);



ALTER TABLE "public"."Backup" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."Dialogues" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "Enable insert for authenticated users only" ON "public"."user_requests" FOR INSERT TO "authenticated" WITH CHECK (true);



CREATE POLICY "Enable read access for all users" ON "public"."Dialogues" FOR SELECT USING (true);



CREATE POLICY "Enable read access for all users" ON "public"."testimonials" FOR SELECT USING (true);



CREATE POLICY "Enable read access for all users" ON "public"."user_data" FOR SELECT USING (true);



CREATE POLICY "Enable read access for all users" ON "public"."user_dialogue_practice" FOR SELECT USING (true);



ALTER TABLE "public"."Feedbacks" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."Issues" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "Prevent payment deletion" ON "public"."payments" FOR DELETE USING (false);



ALTER TABLE "public"."Segments" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "User can read own entitlements" ON "public"."entitlements" FOR SELECT TO "authenticated" USING (("user_id" = ( SELECT "auth"."uid"() AS "uid")));



CREATE POLICY "User can read own results" ON "public"."results" FOR SELECT TO "authenticated" USING (("user_id" = ( SELECT "auth"."uid"() AS "uid")));



CREATE POLICY "User can read own user_data" ON "public"."user_data" FOR SELECT TO "authenticated" USING (("id" = ( SELECT "auth"."uid"() AS "uid")));



CREATE POLICY "Users can delete their own practice data" ON "public"."user_dialogue_practice" FOR DELETE TO "authenticated" USING (("user_id" = "auth"."uid"()));



CREATE POLICY "Users can insert their own data" ON "public"."user_data" FOR INSERT TO "authenticated" WITH CHECK (("auth"."uid"() = "id"));



CREATE POLICY "Users can insert their own payments" ON "public"."payments" FOR INSERT WITH CHECK (("auth"."uid"() = "user_id"));



CREATE POLICY "Users can insert their own practice data" ON "public"."user_dialogue_practice" FOR INSERT TO "authenticated" WITH CHECK (("user_id" = "auth"."uid"()));



CREATE POLICY "Users can insert their own results" ON "public"."results" FOR INSERT TO "authenticated" WITH CHECK (("auth"."uid"() = "user_id"));



CREATE POLICY "Users can only access their own user_data" ON "public"."user_data" FOR SELECT TO "authenticated" USING (("id" = "auth"."uid"()));



CREATE POLICY "Users can read their own entitlements" ON "public"."entitlements" FOR SELECT TO "authenticated" USING ((( SELECT "auth"."uid"() AS "uid") = "user_id"));



CREATE POLICY "Users can read their own practice data" ON "public"."user_dialogue_practice" FOR SELECT TO "authenticated" USING (("user_id" = "auth"."uid"()));



CREATE POLICY "Users can update their own data" ON "public"."user_data" FOR UPDATE TO "authenticated" USING (("auth"."uid"() = "id"));



CREATE POLICY "Users can update their own payments" ON "public"."payments" FOR UPDATE USING (("auth"."uid"() = "user_id")) WITH CHECK (("auth"."uid"() = "user_id"));



CREATE POLICY "Users can update their own practice data" ON "public"."user_dialogue_practice" FOR UPDATE TO "authenticated" USING (("user_id" = "auth"."uid"())) WITH CHECK (("user_id" = "auth"."uid"()));



CREATE POLICY "Users can view their own payments" ON "public"."payments" FOR SELECT USING (("auth"."uid"() = "user_id"));



ALTER TABLE "public"."Vocab" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "authenticated can insert results" ON "public"."results" FOR INSERT TO "authenticated" WITH CHECK (true);



ALTER TABLE "public"."entitlements" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."mock_tests" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."payments" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."promo_users" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."prompts" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."results" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."testimonials" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."user_data" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."user_dialogue_practice" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "user_owns_email_insert" ON "public"."promo_users" FOR INSERT TO "authenticated" WITH CHECK (((NOT ("user_id" IS DISTINCT FROM ( SELECT "auth"."uid"() AS "uid"))) OR (EXISTS ( SELECT 1
   FROM "auth"."users" "u"
  WHERE (("u"."id" = ( SELECT "auth"."uid"() AS "uid")) AND ("lower"(("u"."email")::"text") IS NOT NULL) AND ("lower"(("u"."email")::"text") = ("u"."email")::"text"))))));



CREATE POLICY "user_owns_email_select" ON "public"."promo_users" FOR SELECT TO "authenticated" USING (((NOT ("user_id" IS DISTINCT FROM ( SELECT "auth"."uid"() AS "uid"))) OR (EXISTS ( SELECT 1
   FROM "auth"."users" "u"
  WHERE (("u"."id" = ( SELECT "auth"."uid"() AS "uid")) AND ("lower"(("u"."email")::"text") IS NOT NULL) AND ("lower"(("u"."email")::"text") = ("u"."email")::"text"))))));



CREATE POLICY "user_owns_email_update" ON "public"."promo_users" FOR UPDATE TO "authenticated" USING (((NOT ("user_id" IS DISTINCT FROM ( SELECT "auth"."uid"() AS "uid"))) OR (EXISTS ( SELECT 1
   FROM "auth"."users" "u"
  WHERE (("u"."id" = ( SELECT "auth"."uid"() AS "uid")) AND ("lower"(("u"."email")::"text") IS NOT NULL) AND ("lower"(("u"."email")::"text") = ("u"."email")::"text")))))) WITH CHECK (((NOT ("user_id" IS DISTINCT FROM ( SELECT "auth"."uid"() AS "uid"))) OR (EXISTS ( SELECT 1
   FROM "auth"."users" "u"
  WHERE (("u"."id" = ( SELECT "auth"."uid"() AS "uid")) AND ("lower"(("u"."email")::"text") IS NOT NULL) AND ("lower"(("u"."email")::"text") = ("u"."email")::"text"))))));



ALTER TABLE "public"."user_requests" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "users can view own results" ON "public"."results" FOR SELECT TO "authenticated" USING (("user_id" = "auth"."uid"()));



ALTER TABLE "public"."voices" ENABLE ROW LEVEL SECURITY;




ALTER PUBLICATION "supabase_realtime" OWNER TO "postgres";












GRANT USAGE ON SCHEMA "public" TO "postgres";
GRANT USAGE ON SCHEMA "public" TO "anon";
GRANT USAGE ON SCHEMA "public" TO "authenticated";
GRANT USAGE ON SCHEMA "public" TO "service_role";



GRANT ALL ON FUNCTION "public"."ghstore_in"("cstring") TO "postgres";
GRANT ALL ON FUNCTION "public"."ghstore_in"("cstring") TO "anon";
GRANT ALL ON FUNCTION "public"."ghstore_in"("cstring") TO "authenticated";
GRANT ALL ON FUNCTION "public"."ghstore_in"("cstring") TO "service_role";



GRANT ALL ON FUNCTION "public"."ghstore_out"("public"."ghstore") TO "postgres";
GRANT ALL ON FUNCTION "public"."ghstore_out"("public"."ghstore") TO "anon";
GRANT ALL ON FUNCTION "public"."ghstore_out"("public"."ghstore") TO "authenticated";
GRANT ALL ON FUNCTION "public"."ghstore_out"("public"."ghstore") TO "service_role";



GRANT ALL ON FUNCTION "public"."hstore_in"("cstring") TO "postgres";
GRANT ALL ON FUNCTION "public"."hstore_in"("cstring") TO "anon";
GRANT ALL ON FUNCTION "public"."hstore_in"("cstring") TO "authenticated";
GRANT ALL ON FUNCTION "public"."hstore_in"("cstring") TO "service_role";



GRANT ALL ON FUNCTION "public"."hstore_out"("public"."hstore") TO "postgres";
GRANT ALL ON FUNCTION "public"."hstore_out"("public"."hstore") TO "anon";
GRANT ALL ON FUNCTION "public"."hstore_out"("public"."hstore") TO "authenticated";
GRANT ALL ON FUNCTION "public"."hstore_out"("public"."hstore") TO "service_role";



GRANT ALL ON FUNCTION "public"."hstore_recv"("internal") TO "postgres";
GRANT ALL ON FUNCTION "public"."hstore_recv"("internal") TO "anon";
GRANT ALL ON FUNCTION "public"."hstore_recv"("internal") TO "authenticated";
GRANT ALL ON FUNCTION "public"."hstore_recv"("internal") TO "service_role";



GRANT ALL ON FUNCTION "public"."hstore_send"("public"."hstore") TO "postgres";
GRANT ALL ON FUNCTION "public"."hstore_send"("public"."hstore") TO "anon";
GRANT ALL ON FUNCTION "public"."hstore_send"("public"."hstore") TO "authenticated";
GRANT ALL ON FUNCTION "public"."hstore_send"("public"."hstore") TO "service_role";



GRANT ALL ON FUNCTION "public"."hstore_subscript_handler"("internal") TO "postgres";
GRANT ALL ON FUNCTION "public"."hstore_subscript_handler"("internal") TO "anon";
GRANT ALL ON FUNCTION "public"."hstore_subscript_handler"("internal") TO "authenticated";
GRANT ALL ON FUNCTION "public"."hstore_subscript_handler"("internal") TO "service_role";



GRANT ALL ON FUNCTION "public"."hstore"("text"[]) TO "postgres";
GRANT ALL ON FUNCTION "public"."hstore"("text"[]) TO "anon";
GRANT ALL ON FUNCTION "public"."hstore"("text"[]) TO "authenticated";
GRANT ALL ON FUNCTION "public"."hstore"("text"[]) TO "service_role";



GRANT ALL ON FUNCTION "public"."hstore_to_json"("public"."hstore") TO "postgres";
GRANT ALL ON FUNCTION "public"."hstore_to_json"("public"."hstore") TO "anon";
GRANT ALL ON FUNCTION "public"."hstore_to_json"("public"."hstore") TO "authenticated";
GRANT ALL ON FUNCTION "public"."hstore_to_json"("public"."hstore") TO "service_role";



GRANT ALL ON FUNCTION "public"."hstore_to_jsonb"("public"."hstore") TO "postgres";
GRANT ALL ON FUNCTION "public"."hstore_to_jsonb"("public"."hstore") TO "anon";
GRANT ALL ON FUNCTION "public"."hstore_to_jsonb"("public"."hstore") TO "authenticated";
GRANT ALL ON FUNCTION "public"."hstore_to_jsonb"("public"."hstore") TO "service_role";









































































































































































































GRANT ALL ON FUNCTION "public"."akeys"("public"."hstore") TO "postgres";
GRANT ALL ON FUNCTION "public"."akeys"("public"."hstore") TO "anon";
GRANT ALL ON FUNCTION "public"."akeys"("public"."hstore") TO "authenticated";
GRANT ALL ON FUNCTION "public"."akeys"("public"."hstore") TO "service_role";



GRANT ALL ON FUNCTION "public"."avals"("public"."hstore") TO "postgres";
GRANT ALL ON FUNCTION "public"."avals"("public"."hstore") TO "anon";
GRANT ALL ON FUNCTION "public"."avals"("public"."hstore") TO "authenticated";
GRANT ALL ON FUNCTION "public"."avals"("public"."hstore") TO "service_role";



GRANT ALL ON FUNCTION "public"."bytea_to_text"("data" "bytea") TO "postgres";
GRANT ALL ON FUNCTION "public"."bytea_to_text"("data" "bytea") TO "anon";
GRANT ALL ON FUNCTION "public"."bytea_to_text"("data" "bytea") TO "authenticated";
GRANT ALL ON FUNCTION "public"."bytea_to_text"("data" "bytea") TO "service_role";



GRANT ALL ON FUNCTION "public"."defined"("public"."hstore", "text") TO "postgres";
GRANT ALL ON FUNCTION "public"."defined"("public"."hstore", "text") TO "anon";
GRANT ALL ON FUNCTION "public"."defined"("public"."hstore", "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."defined"("public"."hstore", "text") TO "service_role";



GRANT ALL ON FUNCTION "public"."delete"("public"."hstore", "text"[]) TO "postgres";
GRANT ALL ON FUNCTION "public"."delete"("public"."hstore", "text"[]) TO "anon";
GRANT ALL ON FUNCTION "public"."delete"("public"."hstore", "text"[]) TO "authenticated";
GRANT ALL ON FUNCTION "public"."delete"("public"."hstore", "text"[]) TO "service_role";



GRANT ALL ON FUNCTION "public"."delete"("public"."hstore", "text") TO "postgres";
GRANT ALL ON FUNCTION "public"."delete"("public"."hstore", "text") TO "anon";
GRANT ALL ON FUNCTION "public"."delete"("public"."hstore", "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."delete"("public"."hstore", "text") TO "service_role";



GRANT ALL ON FUNCTION "public"."delete"("public"."hstore", "public"."hstore") TO "postgres";
GRANT ALL ON FUNCTION "public"."delete"("public"."hstore", "public"."hstore") TO "anon";
GRANT ALL ON FUNCTION "public"."delete"("public"."hstore", "public"."hstore") TO "authenticated";
GRANT ALL ON FUNCTION "public"."delete"("public"."hstore", "public"."hstore") TO "service_role";



GRANT ALL ON FUNCTION "public"."each"("hs" "public"."hstore", OUT "key" "text", OUT "value" "text") TO "postgres";
GRANT ALL ON FUNCTION "public"."each"("hs" "public"."hstore", OUT "key" "text", OUT "value" "text") TO "anon";
GRANT ALL ON FUNCTION "public"."each"("hs" "public"."hstore", OUT "key" "text", OUT "value" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."each"("hs" "public"."hstore", OUT "key" "text", OUT "value" "text") TO "service_role";



GRANT ALL ON FUNCTION "public"."entitlements_for_user"() TO "anon";
GRANT ALL ON FUNCTION "public"."entitlements_for_user"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."entitlements_for_user"() TO "service_role";



GRANT ALL ON FUNCTION "public"."exist"("public"."hstore", "text") TO "postgres";
GRANT ALL ON FUNCTION "public"."exist"("public"."hstore", "text") TO "anon";
GRANT ALL ON FUNCTION "public"."exist"("public"."hstore", "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."exist"("public"."hstore", "text") TO "service_role";



GRANT ALL ON FUNCTION "public"."exists_all"("public"."hstore", "text"[]) TO "postgres";
GRANT ALL ON FUNCTION "public"."exists_all"("public"."hstore", "text"[]) TO "anon";
GRANT ALL ON FUNCTION "public"."exists_all"("public"."hstore", "text"[]) TO "authenticated";
GRANT ALL ON FUNCTION "public"."exists_all"("public"."hstore", "text"[]) TO "service_role";



GRANT ALL ON FUNCTION "public"."exists_any"("public"."hstore", "text"[]) TO "postgres";
GRANT ALL ON FUNCTION "public"."exists_any"("public"."hstore", "text"[]) TO "anon";
GRANT ALL ON FUNCTION "public"."exists_any"("public"."hstore", "text"[]) TO "authenticated";
GRANT ALL ON FUNCTION "public"."exists_any"("public"."hstore", "text"[]) TO "service_role";



GRANT ALL ON FUNCTION "public"."fetchval"("public"."hstore", "text") TO "postgres";
GRANT ALL ON FUNCTION "public"."fetchval"("public"."hstore", "text") TO "anon";
GRANT ALL ON FUNCTION "public"."fetchval"("public"."hstore", "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."fetchval"("public"."hstore", "text") TO "service_role";



GRANT ALL ON FUNCTION "public"."generate_tts"("text_input" "text") TO "anon";
GRANT ALL ON FUNCTION "public"."generate_tts"("text_input" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."generate_tts"("text_input" "text") TO "service_role";



GRANT ALL ON FUNCTION "public"."ghstore_compress"("internal") TO "postgres";
GRANT ALL ON FUNCTION "public"."ghstore_compress"("internal") TO "anon";
GRANT ALL ON FUNCTION "public"."ghstore_compress"("internal") TO "authenticated";
GRANT ALL ON FUNCTION "public"."ghstore_compress"("internal") TO "service_role";



GRANT ALL ON FUNCTION "public"."ghstore_consistent"("internal", "public"."hstore", smallint, "oid", "internal") TO "postgres";
GRANT ALL ON FUNCTION "public"."ghstore_consistent"("internal", "public"."hstore", smallint, "oid", "internal") TO "anon";
GRANT ALL ON FUNCTION "public"."ghstore_consistent"("internal", "public"."hstore", smallint, "oid", "internal") TO "authenticated";
GRANT ALL ON FUNCTION "public"."ghstore_consistent"("internal", "public"."hstore", smallint, "oid", "internal") TO "service_role";



GRANT ALL ON FUNCTION "public"."ghstore_decompress"("internal") TO "postgres";
GRANT ALL ON FUNCTION "public"."ghstore_decompress"("internal") TO "anon";
GRANT ALL ON FUNCTION "public"."ghstore_decompress"("internal") TO "authenticated";
GRANT ALL ON FUNCTION "public"."ghstore_decompress"("internal") TO "service_role";



GRANT ALL ON FUNCTION "public"."ghstore_options"("internal") TO "postgres";
GRANT ALL ON FUNCTION "public"."ghstore_options"("internal") TO "anon";
GRANT ALL ON FUNCTION "public"."ghstore_options"("internal") TO "authenticated";
GRANT ALL ON FUNCTION "public"."ghstore_options"("internal") TO "service_role";



GRANT ALL ON FUNCTION "public"."ghstore_penalty"("internal", "internal", "internal") TO "postgres";
GRANT ALL ON FUNCTION "public"."ghstore_penalty"("internal", "internal", "internal") TO "anon";
GRANT ALL ON FUNCTION "public"."ghstore_penalty"("internal", "internal", "internal") TO "authenticated";
GRANT ALL ON FUNCTION "public"."ghstore_penalty"("internal", "internal", "internal") TO "service_role";



GRANT ALL ON FUNCTION "public"."ghstore_picksplit"("internal", "internal") TO "postgres";
GRANT ALL ON FUNCTION "public"."ghstore_picksplit"("internal", "internal") TO "anon";
GRANT ALL ON FUNCTION "public"."ghstore_picksplit"("internal", "internal") TO "authenticated";
GRANT ALL ON FUNCTION "public"."ghstore_picksplit"("internal", "internal") TO "service_role";



GRANT ALL ON FUNCTION "public"."ghstore_same"("public"."ghstore", "public"."ghstore", "internal") TO "postgres";
GRANT ALL ON FUNCTION "public"."ghstore_same"("public"."ghstore", "public"."ghstore", "internal") TO "anon";
GRANT ALL ON FUNCTION "public"."ghstore_same"("public"."ghstore", "public"."ghstore", "internal") TO "authenticated";
GRANT ALL ON FUNCTION "public"."ghstore_same"("public"."ghstore", "public"."ghstore", "internal") TO "service_role";



GRANT ALL ON FUNCTION "public"."ghstore_union"("internal", "internal") TO "postgres";
GRANT ALL ON FUNCTION "public"."ghstore_union"("internal", "internal") TO "anon";
GRANT ALL ON FUNCTION "public"."ghstore_union"("internal", "internal") TO "authenticated";
GRANT ALL ON FUNCTION "public"."ghstore_union"("internal", "internal") TO "service_role";



GRANT ALL ON FUNCTION "public"."gin_consistent_hstore"("internal", smallint, "public"."hstore", integer, "internal", "internal") TO "postgres";
GRANT ALL ON FUNCTION "public"."gin_consistent_hstore"("internal", smallint, "public"."hstore", integer, "internal", "internal") TO "anon";
GRANT ALL ON FUNCTION "public"."gin_consistent_hstore"("internal", smallint, "public"."hstore", integer, "internal", "internal") TO "authenticated";
GRANT ALL ON FUNCTION "public"."gin_consistent_hstore"("internal", smallint, "public"."hstore", integer, "internal", "internal") TO "service_role";



GRANT ALL ON FUNCTION "public"."gin_extract_hstore"("public"."hstore", "internal") TO "postgres";
GRANT ALL ON FUNCTION "public"."gin_extract_hstore"("public"."hstore", "internal") TO "anon";
GRANT ALL ON FUNCTION "public"."gin_extract_hstore"("public"."hstore", "internal") TO "authenticated";
GRANT ALL ON FUNCTION "public"."gin_extract_hstore"("public"."hstore", "internal") TO "service_role";



GRANT ALL ON FUNCTION "public"."gin_extract_hstore_query"("public"."hstore", "internal", smallint, "internal", "internal") TO "postgres";
GRANT ALL ON FUNCTION "public"."gin_extract_hstore_query"("public"."hstore", "internal", smallint, "internal", "internal") TO "anon";
GRANT ALL ON FUNCTION "public"."gin_extract_hstore_query"("public"."hstore", "internal", smallint, "internal", "internal") TO "authenticated";
GRANT ALL ON FUNCTION "public"."gin_extract_hstore_query"("public"."hstore", "internal", smallint, "internal", "internal") TO "service_role";



GRANT ALL ON FUNCTION "public"."handle_promo_user"() TO "anon";
GRANT ALL ON FUNCTION "public"."handle_promo_user"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."handle_promo_user"() TO "service_role";



GRANT ALL ON FUNCTION "public"."handle_user_data"() TO "anon";
GRANT ALL ON FUNCTION "public"."handle_user_data"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."handle_user_data"() TO "service_role";



GRANT ALL ON FUNCTION "public"."hs_concat"("public"."hstore", "public"."hstore") TO "postgres";
GRANT ALL ON FUNCTION "public"."hs_concat"("public"."hstore", "public"."hstore") TO "anon";
GRANT ALL ON FUNCTION "public"."hs_concat"("public"."hstore", "public"."hstore") TO "authenticated";
GRANT ALL ON FUNCTION "public"."hs_concat"("public"."hstore", "public"."hstore") TO "service_role";



GRANT ALL ON FUNCTION "public"."hs_contained"("public"."hstore", "public"."hstore") TO "postgres";
GRANT ALL ON FUNCTION "public"."hs_contained"("public"."hstore", "public"."hstore") TO "anon";
GRANT ALL ON FUNCTION "public"."hs_contained"("public"."hstore", "public"."hstore") TO "authenticated";
GRANT ALL ON FUNCTION "public"."hs_contained"("public"."hstore", "public"."hstore") TO "service_role";



GRANT ALL ON FUNCTION "public"."hs_contains"("public"."hstore", "public"."hstore") TO "postgres";
GRANT ALL ON FUNCTION "public"."hs_contains"("public"."hstore", "public"."hstore") TO "anon";
GRANT ALL ON FUNCTION "public"."hs_contains"("public"."hstore", "public"."hstore") TO "authenticated";
GRANT ALL ON FUNCTION "public"."hs_contains"("public"."hstore", "public"."hstore") TO "service_role";



GRANT ALL ON FUNCTION "public"."hstore"("record") TO "postgres";
GRANT ALL ON FUNCTION "public"."hstore"("record") TO "anon";
GRANT ALL ON FUNCTION "public"."hstore"("record") TO "authenticated";
GRANT ALL ON FUNCTION "public"."hstore"("record") TO "service_role";



GRANT ALL ON FUNCTION "public"."hstore"("text"[], "text"[]) TO "postgres";
GRANT ALL ON FUNCTION "public"."hstore"("text"[], "text"[]) TO "anon";
GRANT ALL ON FUNCTION "public"."hstore"("text"[], "text"[]) TO "authenticated";
GRANT ALL ON FUNCTION "public"."hstore"("text"[], "text"[]) TO "service_role";



GRANT ALL ON FUNCTION "public"."hstore"("text", "text") TO "postgres";
GRANT ALL ON FUNCTION "public"."hstore"("text", "text") TO "anon";
GRANT ALL ON FUNCTION "public"."hstore"("text", "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."hstore"("text", "text") TO "service_role";



GRANT ALL ON FUNCTION "public"."hstore_cmp"("public"."hstore", "public"."hstore") TO "postgres";
GRANT ALL ON FUNCTION "public"."hstore_cmp"("public"."hstore", "public"."hstore") TO "anon";
GRANT ALL ON FUNCTION "public"."hstore_cmp"("public"."hstore", "public"."hstore") TO "authenticated";
GRANT ALL ON FUNCTION "public"."hstore_cmp"("public"."hstore", "public"."hstore") TO "service_role";



GRANT ALL ON FUNCTION "public"."hstore_eq"("public"."hstore", "public"."hstore") TO "postgres";
GRANT ALL ON FUNCTION "public"."hstore_eq"("public"."hstore", "public"."hstore") TO "anon";
GRANT ALL ON FUNCTION "public"."hstore_eq"("public"."hstore", "public"."hstore") TO "authenticated";
GRANT ALL ON FUNCTION "public"."hstore_eq"("public"."hstore", "public"."hstore") TO "service_role";



GRANT ALL ON FUNCTION "public"."hstore_ge"("public"."hstore", "public"."hstore") TO "postgres";
GRANT ALL ON FUNCTION "public"."hstore_ge"("public"."hstore", "public"."hstore") TO "anon";
GRANT ALL ON FUNCTION "public"."hstore_ge"("public"."hstore", "public"."hstore") TO "authenticated";
GRANT ALL ON FUNCTION "public"."hstore_ge"("public"."hstore", "public"."hstore") TO "service_role";



GRANT ALL ON FUNCTION "public"."hstore_gt"("public"."hstore", "public"."hstore") TO "postgres";
GRANT ALL ON FUNCTION "public"."hstore_gt"("public"."hstore", "public"."hstore") TO "anon";
GRANT ALL ON FUNCTION "public"."hstore_gt"("public"."hstore", "public"."hstore") TO "authenticated";
GRANT ALL ON FUNCTION "public"."hstore_gt"("public"."hstore", "public"."hstore") TO "service_role";



GRANT ALL ON FUNCTION "public"."hstore_hash"("public"."hstore") TO "postgres";
GRANT ALL ON FUNCTION "public"."hstore_hash"("public"."hstore") TO "anon";
GRANT ALL ON FUNCTION "public"."hstore_hash"("public"."hstore") TO "authenticated";
GRANT ALL ON FUNCTION "public"."hstore_hash"("public"."hstore") TO "service_role";



GRANT ALL ON FUNCTION "public"."hstore_hash_extended"("public"."hstore", bigint) TO "postgres";
GRANT ALL ON FUNCTION "public"."hstore_hash_extended"("public"."hstore", bigint) TO "anon";
GRANT ALL ON FUNCTION "public"."hstore_hash_extended"("public"."hstore", bigint) TO "authenticated";
GRANT ALL ON FUNCTION "public"."hstore_hash_extended"("public"."hstore", bigint) TO "service_role";



GRANT ALL ON FUNCTION "public"."hstore_le"("public"."hstore", "public"."hstore") TO "postgres";
GRANT ALL ON FUNCTION "public"."hstore_le"("public"."hstore", "public"."hstore") TO "anon";
GRANT ALL ON FUNCTION "public"."hstore_le"("public"."hstore", "public"."hstore") TO "authenticated";
GRANT ALL ON FUNCTION "public"."hstore_le"("public"."hstore", "public"."hstore") TO "service_role";



GRANT ALL ON FUNCTION "public"."hstore_lt"("public"."hstore", "public"."hstore") TO "postgres";
GRANT ALL ON FUNCTION "public"."hstore_lt"("public"."hstore", "public"."hstore") TO "anon";
GRANT ALL ON FUNCTION "public"."hstore_lt"("public"."hstore", "public"."hstore") TO "authenticated";
GRANT ALL ON FUNCTION "public"."hstore_lt"("public"."hstore", "public"."hstore") TO "service_role";



GRANT ALL ON FUNCTION "public"."hstore_ne"("public"."hstore", "public"."hstore") TO "postgres";
GRANT ALL ON FUNCTION "public"."hstore_ne"("public"."hstore", "public"."hstore") TO "anon";
GRANT ALL ON FUNCTION "public"."hstore_ne"("public"."hstore", "public"."hstore") TO "authenticated";
GRANT ALL ON FUNCTION "public"."hstore_ne"("public"."hstore", "public"."hstore") TO "service_role";



GRANT ALL ON FUNCTION "public"."hstore_to_array"("public"."hstore") TO "postgres";
GRANT ALL ON FUNCTION "public"."hstore_to_array"("public"."hstore") TO "anon";
GRANT ALL ON FUNCTION "public"."hstore_to_array"("public"."hstore") TO "authenticated";
GRANT ALL ON FUNCTION "public"."hstore_to_array"("public"."hstore") TO "service_role";



GRANT ALL ON FUNCTION "public"."hstore_to_json_loose"("public"."hstore") TO "postgres";
GRANT ALL ON FUNCTION "public"."hstore_to_json_loose"("public"."hstore") TO "anon";
GRANT ALL ON FUNCTION "public"."hstore_to_json_loose"("public"."hstore") TO "authenticated";
GRANT ALL ON FUNCTION "public"."hstore_to_json_loose"("public"."hstore") TO "service_role";



GRANT ALL ON FUNCTION "public"."hstore_to_jsonb_loose"("public"."hstore") TO "postgres";
GRANT ALL ON FUNCTION "public"."hstore_to_jsonb_loose"("public"."hstore") TO "anon";
GRANT ALL ON FUNCTION "public"."hstore_to_jsonb_loose"("public"."hstore") TO "authenticated";
GRANT ALL ON FUNCTION "public"."hstore_to_jsonb_loose"("public"."hstore") TO "service_role";



GRANT ALL ON FUNCTION "public"."hstore_to_matrix"("public"."hstore") TO "postgres";
GRANT ALL ON FUNCTION "public"."hstore_to_matrix"("public"."hstore") TO "anon";
GRANT ALL ON FUNCTION "public"."hstore_to_matrix"("public"."hstore") TO "authenticated";
GRANT ALL ON FUNCTION "public"."hstore_to_matrix"("public"."hstore") TO "service_role";



GRANT ALL ON FUNCTION "public"."hstore_version_diag"("public"."hstore") TO "postgres";
GRANT ALL ON FUNCTION "public"."hstore_version_diag"("public"."hstore") TO "anon";
GRANT ALL ON FUNCTION "public"."hstore_version_diag"("public"."hstore") TO "authenticated";
GRANT ALL ON FUNCTION "public"."hstore_version_diag"("public"."hstore") TO "service_role";



GRANT ALL ON FUNCTION "public"."http"("request" "public"."http_request") TO "postgres";
GRANT ALL ON FUNCTION "public"."http"("request" "public"."http_request") TO "anon";
GRANT ALL ON FUNCTION "public"."http"("request" "public"."http_request") TO "authenticated";
GRANT ALL ON FUNCTION "public"."http"("request" "public"."http_request") TO "service_role";



GRANT ALL ON FUNCTION "public"."http_delete"("uri" character varying) TO "postgres";
GRANT ALL ON FUNCTION "public"."http_delete"("uri" character varying) TO "anon";
GRANT ALL ON FUNCTION "public"."http_delete"("uri" character varying) TO "authenticated";
GRANT ALL ON FUNCTION "public"."http_delete"("uri" character varying) TO "service_role";



GRANT ALL ON FUNCTION "public"."http_delete"("uri" character varying, "content" character varying, "content_type" character varying) TO "postgres";
GRANT ALL ON FUNCTION "public"."http_delete"("uri" character varying, "content" character varying, "content_type" character varying) TO "anon";
GRANT ALL ON FUNCTION "public"."http_delete"("uri" character varying, "content" character varying, "content_type" character varying) TO "authenticated";
GRANT ALL ON FUNCTION "public"."http_delete"("uri" character varying, "content" character varying, "content_type" character varying) TO "service_role";



GRANT ALL ON FUNCTION "public"."http_get"("uri" character varying) TO "postgres";
GRANT ALL ON FUNCTION "public"."http_get"("uri" character varying) TO "anon";
GRANT ALL ON FUNCTION "public"."http_get"("uri" character varying) TO "authenticated";
GRANT ALL ON FUNCTION "public"."http_get"("uri" character varying) TO "service_role";



GRANT ALL ON FUNCTION "public"."http_get"("uri" character varying, "data" "jsonb") TO "postgres";
GRANT ALL ON FUNCTION "public"."http_get"("uri" character varying, "data" "jsonb") TO "anon";
GRANT ALL ON FUNCTION "public"."http_get"("uri" character varying, "data" "jsonb") TO "authenticated";
GRANT ALL ON FUNCTION "public"."http_get"("uri" character varying, "data" "jsonb") TO "service_role";



GRANT ALL ON FUNCTION "public"."http_head"("uri" character varying) TO "postgres";
GRANT ALL ON FUNCTION "public"."http_head"("uri" character varying) TO "anon";
GRANT ALL ON FUNCTION "public"."http_head"("uri" character varying) TO "authenticated";
GRANT ALL ON FUNCTION "public"."http_head"("uri" character varying) TO "service_role";



GRANT ALL ON FUNCTION "public"."http_header"("field" character varying, "value" character varying) TO "postgres";
GRANT ALL ON FUNCTION "public"."http_header"("field" character varying, "value" character varying) TO "anon";
GRANT ALL ON FUNCTION "public"."http_header"("field" character varying, "value" character varying) TO "authenticated";
GRANT ALL ON FUNCTION "public"."http_header"("field" character varying, "value" character varying) TO "service_role";



GRANT ALL ON FUNCTION "public"."http_list_curlopt"() TO "postgres";
GRANT ALL ON FUNCTION "public"."http_list_curlopt"() TO "anon";
GRANT ALL ON FUNCTION "public"."http_list_curlopt"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."http_list_curlopt"() TO "service_role";



GRANT ALL ON FUNCTION "public"."http_patch"("uri" character varying, "content" character varying, "content_type" character varying) TO "postgres";
GRANT ALL ON FUNCTION "public"."http_patch"("uri" character varying, "content" character varying, "content_type" character varying) TO "anon";
GRANT ALL ON FUNCTION "public"."http_patch"("uri" character varying, "content" character varying, "content_type" character varying) TO "authenticated";
GRANT ALL ON FUNCTION "public"."http_patch"("uri" character varying, "content" character varying, "content_type" character varying) TO "service_role";



GRANT ALL ON FUNCTION "public"."http_post"("uri" character varying, "data" "jsonb") TO "postgres";
GRANT ALL ON FUNCTION "public"."http_post"("uri" character varying, "data" "jsonb") TO "anon";
GRANT ALL ON FUNCTION "public"."http_post"("uri" character varying, "data" "jsonb") TO "authenticated";
GRANT ALL ON FUNCTION "public"."http_post"("uri" character varying, "data" "jsonb") TO "service_role";



GRANT ALL ON FUNCTION "public"."http_post"("uri" character varying, "content" character varying, "content_type" character varying) TO "postgres";
GRANT ALL ON FUNCTION "public"."http_post"("uri" character varying, "content" character varying, "content_type" character varying) TO "anon";
GRANT ALL ON FUNCTION "public"."http_post"("uri" character varying, "content" character varying, "content_type" character varying) TO "authenticated";
GRANT ALL ON FUNCTION "public"."http_post"("uri" character varying, "content" character varying, "content_type" character varying) TO "service_role";



GRANT ALL ON FUNCTION "public"."http_put"("uri" character varying, "content" character varying, "content_type" character varying) TO "postgres";
GRANT ALL ON FUNCTION "public"."http_put"("uri" character varying, "content" character varying, "content_type" character varying) TO "anon";
GRANT ALL ON FUNCTION "public"."http_put"("uri" character varying, "content" character varying, "content_type" character varying) TO "authenticated";
GRANT ALL ON FUNCTION "public"."http_put"("uri" character varying, "content" character varying, "content_type" character varying) TO "service_role";



GRANT ALL ON FUNCTION "public"."http_reset_curlopt"() TO "postgres";
GRANT ALL ON FUNCTION "public"."http_reset_curlopt"() TO "anon";
GRANT ALL ON FUNCTION "public"."http_reset_curlopt"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."http_reset_curlopt"() TO "service_role";



GRANT ALL ON FUNCTION "public"."http_set_curlopt"("curlopt" character varying, "value" character varying) TO "postgres";
GRANT ALL ON FUNCTION "public"."http_set_curlopt"("curlopt" character varying, "value" character varying) TO "anon";
GRANT ALL ON FUNCTION "public"."http_set_curlopt"("curlopt" character varying, "value" character varying) TO "authenticated";
GRANT ALL ON FUNCTION "public"."http_set_curlopt"("curlopt" character varying, "value" character varying) TO "service_role";



GRANT ALL ON FUNCTION "public"."insert_dialogue_and_segments"("p_title" "text", "p_phrases" "text", "p_last_active" "date", "p_segments" "jsonb") TO "anon";
GRANT ALL ON FUNCTION "public"."insert_dialogue_and_segments"("p_title" "text", "p_phrases" "text", "p_last_active" "date", "p_segments" "jsonb") TO "authenticated";
GRANT ALL ON FUNCTION "public"."insert_dialogue_and_segments"("p_title" "text", "p_phrases" "text", "p_last_active" "date", "p_segments" "jsonb") TO "service_role";



GRANT ALL ON FUNCTION "public"."insert_dialogue_and_segments"("p_title" "text", "p_phrases" "text", "p_last_active" "text", "p_occurrences" integer, "p_segments" "jsonb") TO "anon";
GRANT ALL ON FUNCTION "public"."insert_dialogue_and_segments"("p_title" "text", "p_phrases" "text", "p_last_active" "text", "p_occurrences" integer, "p_segments" "jsonb") TO "authenticated";
GRANT ALL ON FUNCTION "public"."insert_dialogue_and_segments"("p_title" "text", "p_phrases" "text", "p_last_active" "text", "p_occurrences" integer, "p_segments" "jsonb") TO "service_role";



GRANT ALL ON FUNCTION "public"."insert_dialogue_with_segments"("data" "jsonb") TO "anon";
GRANT ALL ON FUNCTION "public"."insert_dialogue_with_segments"("data" "jsonb") TO "authenticated";
GRANT ALL ON FUNCTION "public"."insert_dialogue_with_segments"("data" "jsonb") TO "service_role";



GRANT ALL ON FUNCTION "public"."isdefined"("public"."hstore", "text") TO "postgres";
GRANT ALL ON FUNCTION "public"."isdefined"("public"."hstore", "text") TO "anon";
GRANT ALL ON FUNCTION "public"."isdefined"("public"."hstore", "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."isdefined"("public"."hstore", "text") TO "service_role";



GRANT ALL ON FUNCTION "public"."isexists"("public"."hstore", "text") TO "postgres";
GRANT ALL ON FUNCTION "public"."isexists"("public"."hstore", "text") TO "anon";
GRANT ALL ON FUNCTION "public"."isexists"("public"."hstore", "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."isexists"("public"."hstore", "text") TO "service_role";



GRANT ALL ON FUNCTION "public"."normalize_email"() TO "anon";
GRANT ALL ON FUNCTION "public"."normalize_email"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."normalize_email"() TO "service_role";



GRANT ALL ON FUNCTION "public"."populate_record"("anyelement", "public"."hstore") TO "postgres";
GRANT ALL ON FUNCTION "public"."populate_record"("anyelement", "public"."hstore") TO "anon";
GRANT ALL ON FUNCTION "public"."populate_record"("anyelement", "public"."hstore") TO "authenticated";
GRANT ALL ON FUNCTION "public"."populate_record"("anyelement", "public"."hstore") TO "service_role";



GRANT ALL ON FUNCTION "public"."remove_audio"("p_id" bigint, "p_lang" "text") TO "anon";
GRANT ALL ON FUNCTION "public"."remove_audio"("p_id" bigint, "p_lang" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."remove_audio"("p_id" bigint, "p_lang" "text") TO "service_role";



GRANT ALL ON FUNCTION "public"."remove_segment_and_audio"("p_id" bigint, "p_lang" "text") TO "anon";
GRANT ALL ON FUNCTION "public"."remove_segment_and_audio"("p_id" bigint, "p_lang" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."remove_segment_and_audio"("p_id" bigint, "p_lang" "text") TO "service_role";



GRANT ALL ON FUNCTION "public"."results_update_mock_avg_trigger"() TO "anon";
GRANT ALL ON FUNCTION "public"."results_update_mock_avg_trigger"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."results_update_mock_avg_trigger"() TO "service_role";



GRANT ALL ON FUNCTION "public"."set_updated_at"() TO "anon";
GRANT ALL ON FUNCTION "public"."set_updated_at"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."set_updated_at"() TO "service_role";



GRANT ALL ON FUNCTION "public"."skeys"("public"."hstore") TO "postgres";
GRANT ALL ON FUNCTION "public"."skeys"("public"."hstore") TO "anon";
GRANT ALL ON FUNCTION "public"."skeys"("public"."hstore") TO "authenticated";
GRANT ALL ON FUNCTION "public"."skeys"("public"."hstore") TO "service_role";



GRANT ALL ON FUNCTION "public"."slice"("public"."hstore", "text"[]) TO "postgres";
GRANT ALL ON FUNCTION "public"."slice"("public"."hstore", "text"[]) TO "anon";
GRANT ALL ON FUNCTION "public"."slice"("public"."hstore", "text"[]) TO "authenticated";
GRANT ALL ON FUNCTION "public"."slice"("public"."hstore", "text"[]) TO "service_role";



GRANT ALL ON FUNCTION "public"."slice_array"("public"."hstore", "text"[]) TO "postgres";
GRANT ALL ON FUNCTION "public"."slice_array"("public"."hstore", "text"[]) TO "anon";
GRANT ALL ON FUNCTION "public"."slice_array"("public"."hstore", "text"[]) TO "authenticated";
GRANT ALL ON FUNCTION "public"."slice_array"("public"."hstore", "text"[]) TO "service_role";



GRANT ALL ON FUNCTION "public"."svals"("public"."hstore") TO "postgres";
GRANT ALL ON FUNCTION "public"."svals"("public"."hstore") TO "anon";
GRANT ALL ON FUNCTION "public"."svals"("public"."hstore") TO "authenticated";
GRANT ALL ON FUNCTION "public"."svals"("public"."hstore") TO "service_role";



GRANT ALL ON FUNCTION "public"."tconvert"("text", "text") TO "postgres";
GRANT ALL ON FUNCTION "public"."tconvert"("text", "text") TO "anon";
GRANT ALL ON FUNCTION "public"."tconvert"("text", "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."tconvert"("text", "text") TO "service_role";



GRANT ALL ON FUNCTION "public"."text_to_bytea"("data" "text") TO "postgres";
GRANT ALL ON FUNCTION "public"."text_to_bytea"("data" "text") TO "anon";
GRANT ALL ON FUNCTION "public"."text_to_bytea"("data" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."text_to_bytea"("data" "text") TO "service_role";



GRANT ALL ON FUNCTION "public"."trg_results_update_mock_avg_fn"() TO "anon";
GRANT ALL ON FUNCTION "public"."trg_results_update_mock_avg_fn"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."trg_results_update_mock_avg_fn"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."update_mock_average_score"("p_mock_id" bigint) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."update_mock_average_score"("p_mock_id" bigint) TO "anon";
GRANT ALL ON FUNCTION "public"."update_mock_average_score"("p_mock_id" bigint) TO "authenticated";
GRANT ALL ON FUNCTION "public"."update_mock_average_score"("p_mock_id" bigint) TO "service_role";



GRANT ALL ON FUNCTION "public"."update_segment_and_delete_audio"("p_id" bigint, "p_lang" "text", "new_text" "text") TO "anon";
GRANT ALL ON FUNCTION "public"."update_segment_and_delete_audio"("p_id" bigint, "p_lang" "text", "new_text" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."update_segment_and_delete_audio"("p_id" bigint, "p_lang" "text", "new_text" "text") TO "service_role";



GRANT ALL ON FUNCTION "public"."update_segment_and_delete_audio"("p_id" bigint, "p_lang" "text", "new_text" "text", "dry_run" boolean) TO "anon";
GRANT ALL ON FUNCTION "public"."update_segment_and_delete_audio"("p_id" bigint, "p_lang" "text", "new_text" "text", "dry_run" boolean) TO "authenticated";
GRANT ALL ON FUNCTION "public"."update_segment_and_delete_audio"("p_id" bigint, "p_lang" "text", "new_text" "text", "dry_run" boolean) TO "service_role";



GRANT ALL ON FUNCTION "public"."urlencode"("string" "bytea") TO "postgres";
GRANT ALL ON FUNCTION "public"."urlencode"("string" "bytea") TO "anon";
GRANT ALL ON FUNCTION "public"."urlencode"("string" "bytea") TO "authenticated";
GRANT ALL ON FUNCTION "public"."urlencode"("string" "bytea") TO "service_role";



GRANT ALL ON FUNCTION "public"."urlencode"("data" "jsonb") TO "postgres";
GRANT ALL ON FUNCTION "public"."urlencode"("data" "jsonb") TO "anon";
GRANT ALL ON FUNCTION "public"."urlencode"("data" "jsonb") TO "authenticated";
GRANT ALL ON FUNCTION "public"."urlencode"("data" "jsonb") TO "service_role";



GRANT ALL ON FUNCTION "public"."urlencode"("string" character varying) TO "postgres";
GRANT ALL ON FUNCTION "public"."urlencode"("string" character varying) TO "anon";
GRANT ALL ON FUNCTION "public"."urlencode"("string" character varying) TO "authenticated";
GRANT ALL ON FUNCTION "public"."urlencode"("string" character varying) TO "service_role";
























GRANT ALL ON TABLE "public"."Audios" TO "anon";
GRANT ALL ON TABLE "public"."Audios" TO "authenticated";
GRANT ALL ON TABLE "public"."Audios" TO "service_role";



GRANT ALL ON TABLE "public"."Backup" TO "anon";
GRANT ALL ON TABLE "public"."Backup" TO "authenticated";
GRANT ALL ON TABLE "public"."Backup" TO "service_role";



GRANT ALL ON SEQUENCE "public"."Backup_id_seq" TO "anon";
GRANT ALL ON SEQUENCE "public"."Backup_id_seq" TO "authenticated";
GRANT ALL ON SEQUENCE "public"."Backup_id_seq" TO "service_role";



GRANT ALL ON TABLE "public"."Dialogues" TO "anon";
GRANT ALL ON TABLE "public"."Dialogues" TO "authenticated";
GRANT ALL ON TABLE "public"."Dialogues" TO "service_role";



GRANT ALL ON SEQUENCE "public"."Dialogue_id_seq" TO "anon";
GRANT ALL ON SEQUENCE "public"."Dialogue_id_seq" TO "authenticated";
GRANT ALL ON SEQUENCE "public"."Dialogue_id_seq" TO "service_role";



GRANT ALL ON TABLE "public"."Feedbacks" TO "anon";
GRANT ALL ON TABLE "public"."Feedbacks" TO "authenticated";
GRANT ALL ON TABLE "public"."Feedbacks" TO "service_role";



GRANT ALL ON TABLE "public"."Issues" TO "anon";
GRANT ALL ON TABLE "public"."Issues" TO "authenticated";
GRANT ALL ON TABLE "public"."Issues" TO "service_role";



GRANT ALL ON SEQUENCE "public"."Issues_id_seq" TO "anon";
GRANT ALL ON SEQUENCE "public"."Issues_id_seq" TO "authenticated";
GRANT ALL ON SEQUENCE "public"."Issues_id_seq" TO "service_role";



GRANT ALL ON TABLE "public"."Segments" TO "anon";
GRANT ALL ON TABLE "public"."Segments" TO "authenticated";
GRANT ALL ON TABLE "public"."Segments" TO "service_role";



GRANT ALL ON SEQUENCE "public"."Segments_duplicate_id_seq" TO "anon";
GRANT ALL ON SEQUENCE "public"."Segments_duplicate_id_seq" TO "authenticated";
GRANT ALL ON SEQUENCE "public"."Segments_duplicate_id_seq" TO "service_role";



GRANT ALL ON SEQUENCE "public"."Segments_id_seq" TO "anon";
GRANT ALL ON SEQUENCE "public"."Segments_id_seq" TO "authenticated";
GRANT ALL ON SEQUENCE "public"."Segments_id_seq" TO "service_role";



GRANT ALL ON TABLE "public"."Vocab" TO "anon";
GRANT ALL ON TABLE "public"."Vocab" TO "authenticated";
GRANT ALL ON TABLE "public"."Vocab" TO "service_role";



GRANT ALL ON TABLE "public"."dialogues_public" TO "anon";
GRANT ALL ON TABLE "public"."dialogues_public" TO "authenticated";
GRANT ALL ON TABLE "public"."dialogues_public" TO "service_role";



GRANT ALL ON TABLE "public"."user_data" TO "anon";
GRANT ALL ON TABLE "public"."user_data" TO "authenticated";
GRANT ALL ON TABLE "public"."user_data" TO "service_role";



GRANT ALL ON TABLE "public"."user_dialogue_practice" TO "anon";
GRANT ALL ON TABLE "public"."user_dialogue_practice" TO "authenticated";
GRANT ALL ON TABLE "public"."user_dialogue_practice" TO "service_role";



GRANT ALL ON TABLE "public"."dialogues_with_practiced_count_all_users" TO "anon";
GRANT ALL ON TABLE "public"."dialogues_with_practiced_count_all_users" TO "authenticated";
GRANT ALL ON TABLE "public"."dialogues_with_practiced_count_all_users" TO "service_role";



GRANT ALL ON TABLE "public"."entitlements" TO "anon";
GRANT ALL ON TABLE "public"."entitlements" TO "authenticated";
GRANT ALL ON TABLE "public"."entitlements" TO "service_role";



GRANT ALL ON TABLE "public"."mock_tests" TO "anon";
GRANT ALL ON TABLE "public"."mock_tests" TO "authenticated";
GRANT ALL ON TABLE "public"."mock_tests" TO "service_role";



GRANT ALL ON SEQUENCE "public"."mock_tests_id_seq" TO "anon";
GRANT ALL ON SEQUENCE "public"."mock_tests_id_seq" TO "authenticated";
GRANT ALL ON SEQUENCE "public"."mock_tests_id_seq" TO "service_role";



GRANT ALL ON TABLE "public"."newdialogues_with_practiced_count_all_users" TO "anon";
GRANT ALL ON TABLE "public"."newdialogues_with_practiced_count_all_users" TO "authenticated";
GRANT ALL ON TABLE "public"."newdialogues_with_practiced_count_all_users" TO "service_role";



GRANT ALL ON TABLE "public"."payments" TO "anon";
GRANT ALL ON TABLE "public"."payments" TO "authenticated";
GRANT ALL ON TABLE "public"."payments" TO "service_role";



GRANT ALL ON TABLE "public"."promo_users" TO "service_role";
GRANT SELECT,INSERT,UPDATE ON TABLE "public"."promo_users" TO "authenticated";



GRANT ALL ON TABLE "public"."prompts" TO "anon";
GRANT ALL ON TABLE "public"."prompts" TO "authenticated";
GRANT ALL ON TABLE "public"."prompts" TO "service_role";



GRANT ALL ON SEQUENCE "public"."prompts_id_seq" TO "anon";
GRANT ALL ON SEQUENCE "public"."prompts_id_seq" TO "authenticated";
GRANT ALL ON SEQUENCE "public"."prompts_id_seq" TO "service_role";



GRANT ALL ON TABLE "public"."results" TO "anon";
GRANT ALL ON TABLE "public"."results" TO "authenticated";
GRANT ALL ON TABLE "public"."results" TO "service_role";



GRANT ALL ON SEQUENCE "public"."results_id_seq" TO "anon";
GRANT ALL ON SEQUENCE "public"."results_id_seq" TO "authenticated";
GRANT ALL ON SEQUENCE "public"."results_id_seq" TO "service_role";



GRANT ALL ON TABLE "public"."testimonials" TO "anon";
GRANT ALL ON TABLE "public"."testimonials" TO "authenticated";
GRANT ALL ON TABLE "public"."testimonials" TO "service_role";



GRANT ALL ON SEQUENCE "public"."testimonials_id_seq" TO "anon";
GRANT ALL ON SEQUENCE "public"."testimonials_id_seq" TO "authenticated";
GRANT ALL ON SEQUENCE "public"."testimonials_id_seq" TO "service_role";



GRANT ALL ON TABLE "public"."user_billing_overview" TO "anon";
GRANT ALL ON TABLE "public"."user_billing_overview" TO "authenticated";
GRANT ALL ON TABLE "public"."user_billing_overview" TO "service_role";



GRANT ALL ON TABLE "public"."user_info" TO "anon";
GRANT ALL ON TABLE "public"."user_info" TO "authenticated";
GRANT ALL ON TABLE "public"."user_info" TO "service_role";



GRANT ALL ON TABLE "public"."user_overview" TO "anon";
GRANT ALL ON TABLE "public"."user_overview" TO "authenticated";
GRANT ALL ON TABLE "public"."user_overview" TO "service_role";



GRANT ALL ON TABLE "public"."user_requests" TO "anon";
GRANT ALL ON TABLE "public"."user_requests" TO "authenticated";
GRANT ALL ON TABLE "public"."user_requests" TO "service_role";



GRANT ALL ON SEQUENCE "public"."user_requests_id_seq" TO "anon";
GRANT ALL ON SEQUENCE "public"."user_requests_id_seq" TO "authenticated";
GRANT ALL ON SEQUENCE "public"."user_requests_id_seq" TO "service_role";



GRANT ALL ON TABLE "public"."user_with_payments" TO "anon";
GRANT ALL ON TABLE "public"."user_with_payments" TO "authenticated";
GRANT ALL ON TABLE "public"."user_with_payments" TO "service_role";



GRANT ALL ON TABLE "public"."user_with_payments_and_practiced" TO "anon";
GRANT ALL ON TABLE "public"."user_with_payments_and_practiced" TO "authenticated";
GRANT ALL ON TABLE "public"."user_with_payments_and_practiced" TO "service_role";



GRANT ALL ON SEQUENCE "public"."vocab_id_seq" TO "anon";
GRANT ALL ON SEQUENCE "public"."vocab_id_seq" TO "authenticated";
GRANT ALL ON SEQUENCE "public"."vocab_id_seq" TO "service_role";



GRANT ALL ON TABLE "public"."voices" TO "anon";
GRANT ALL ON TABLE "public"."voices" TO "authenticated";
GRANT ALL ON TABLE "public"."voices" TO "service_role";



GRANT ALL ON SEQUENCE "public"."voices_id_seq" TO "anon";
GRANT ALL ON SEQUENCE "public"."voices_id_seq" TO "authenticated";
GRANT ALL ON SEQUENCE "public"."voices_id_seq" TO "service_role";



GRANT ALL ON TABLE "public"."search_dialogues_matview" TO "anon";
GRANT ALL ON TABLE "public"."search_dialogues_matview" TO "authenticated";
GRANT ALL ON TABLE "public"."search_dialogues_matview" TO "service_role";



ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON SEQUENCES  TO "postgres";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON SEQUENCES  TO "anon";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON SEQUENCES  TO "authenticated";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON SEQUENCES  TO "service_role";






ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON FUNCTIONS  TO "postgres";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON FUNCTIONS  TO "anon";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON FUNCTIONS  TO "authenticated";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON FUNCTIONS  TO "service_role";






ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON TABLES  TO "postgres";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON TABLES  TO "anon";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON TABLES  TO "authenticated";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON TABLES  TO "service_role";






























drop policy "Allow service_role and authenticated users to delete Audios" on "public"."Audios";

drop policy "Allow service_role and authenticated users to insert Audios" on "public"."Audios";

drop policy "Allow service_role and authenticated users to read Audios" on "public"."Audios";

drop policy "Allow service_role and authenticated users to update Audios" on "public"."Audios";

revoke delete on table "public"."promo_users" from "anon";

revoke insert on table "public"."promo_users" from "anon";

revoke references on table "public"."promo_users" from "anon";

revoke select on table "public"."promo_users" from "anon";

revoke trigger on table "public"."promo_users" from "anon";

revoke truncate on table "public"."promo_users" from "anon";

revoke update on table "public"."promo_users" from "anon";

revoke delete on table "public"."promo_users" from "authenticated";

revoke references on table "public"."promo_users" from "authenticated";

revoke trigger on table "public"."promo_users" from "authenticated";

revoke truncate on table "public"."promo_users" from "authenticated";


  create policy "Allow service_role and authenticated users to delete Audios"
  on "public"."Audios"
  as permissive
  for delete
  to service_role, authenticated
using (true);



  create policy "Allow service_role and authenticated users to insert Audios"
  on "public"."Audios"
  as permissive
  for insert
  to service_role, authenticated
with check (true);



  create policy "Allow service_role and authenticated users to read Audios"
  on "public"."Audios"
  as permissive
  for select
  to service_role, authenticated
using (true);



  create policy "Allow service_role and authenticated users to update Audios"
  on "public"."Audios"
  as permissive
  for update
  to service_role, authenticated
using (true)
with check (true);


CREATE TRIGGER on_auth_user_changed AFTER INSERT OR UPDATE ON auth.users FOR EACH ROW EXECUTE FUNCTION public.handle_user_data();


  create policy "Enable insert for authenticated users only"
  on "storage"."buckets"
  as permissive
  for insert
  to authenticated
with check (true);



  create policy "Enable insert for authenticated users only"
  on "storage"."objects"
  as permissive
  for all
  to authenticated;



  create policy "Give users authenticated access to folder c5wwbm_0"
  on "storage"."objects"
  as permissive
  for select
  to public
using (((bucket_id = 'recordings'::text) AND (auth.role() = 'authenticated'::text)));



  create policy "Give users authenticated access to folder c5wwbm_1"
  on "storage"."objects"
  as permissive
  for insert
  to public
with check (((bucket_id = 'recordings'::text) AND (auth.role() = 'authenticated'::text)));



  create policy "Give users authenticated access to folder c5wwbm_2"
  on "storage"."objects"
  as permissive
  for update
  to public
using (((bucket_id = 'recordings'::text) AND (auth.role() = 'authenticated'::text)));



  create policy "Give users authenticated access to folder c5wwbm_3"
  on "storage"."objects"
  as permissive
  for delete
  to public
using (((bucket_id = 'recordings'::text) AND ((storage.foldername(name))[1] = 'private'::text) AND (auth.role() = 'authenticated'::text)));



  create policy "feedback_upload_policy 1vv3iit_0"
  on "storage"."objects"
  as permissive
  for insert
  to authenticated
with check ((bucket_id = 'feedback'::text));



