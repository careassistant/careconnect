\restrict CN4C7RMHimsXDTNSwSbAiaYE80wyYwhu9Nina3eJZL2XnUsh0hDvwAOPaBcpXR8

-- Dumped from database version 17.7 (Homebrew)
-- Dumped by pg_dump version 17.7 (Homebrew)

SET statement_timeout = 0;
SET lock_timeout = 0;
SET idle_in_transaction_session_timeout = 0;
SET transaction_timeout = 0;
SET client_encoding = 'UTF8';
SET standard_conforming_strings = on;
SELECT pg_catalog.set_config('search_path', '', false);
SET check_function_bodies = false;
SET xmloption = content;
SET client_min_messages = warning;
SET row_security = off;

--
-- Name: paradedb; Type: SCHEMA; Schema: -; Owner: -
--

CREATE SCHEMA paradedb;


--
-- Name: public; Type: SCHEMA; Schema: -; Owner: -
--

CREATE SCHEMA public;


--
-- Name: SCHEMA public; Type: COMMENT; Schema: -; Owner: -
--

COMMENT ON SCHEMA public IS 'standard public schema';


--
-- Name: shared_extensions; Type: SCHEMA; Schema: -; Owner: -
--

CREATE SCHEMA shared_extensions;


SET default_tablespace = '';

SET default_table_access_method = heap;

--
-- Name: accounts; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.accounts (
    id bigint NOT NULL,
    email character varying DEFAULT ''::character varying NOT NULL,
    encrypted_password character varying DEFAULT ''::character varying NOT NULL,
    status integer,
    name character varying,
    first_name character varying,
    last_name character varying,
    middle_name character varying,
    name_prefix character varying,
    name_suffix character varying,
    gender integer,
    current_tenant_name character varying,
    locale character varying DEFAULT 'en'::character varying,
    timezone character varying DEFAULT 'Asia/Manila'::character varying,
    features jsonb,
    reset_password_token character varying,
    reset_password_sent_at timestamp(6) without time zone,
    remember_created_at timestamp(6) without time zone,
    sign_in_count integer DEFAULT 0 NOT NULL,
    current_sign_in_at timestamp(6) without time zone,
    last_sign_in_at timestamp(6) without time zone,
    current_sign_in_ip character varying,
    last_sign_in_ip character varying,
    confirmation_token character varying,
    confirmed_at timestamp(6) without time zone,
    confirmation_sent_at timestamp(6) without time zone,
    unconfirmed_email character varying,
    failed_attempts integer DEFAULT 0 NOT NULL,
    unlock_token character varying,
    locked_at timestamp(6) without time zone,
    created_at timestamp(6) without time zone NOT NULL,
    updated_at timestamp(6) without time zone NOT NULL
);


--
-- Name: accounts_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.accounts_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: accounts_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.accounts_id_seq OWNED BY public.accounts.id;


--
-- Name: active_storage_attachments; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.active_storage_attachments (
    id bigint NOT NULL,
    name character varying NOT NULL,
    record_type character varying NOT NULL,
    record_id bigint NOT NULL,
    blob_id bigint NOT NULL,
    created_at timestamp(6) without time zone NOT NULL
);


--
-- Name: active_storage_attachments_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.active_storage_attachments_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: active_storage_attachments_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.active_storage_attachments_id_seq OWNED BY public.active_storage_attachments.id;


--
-- Name: active_storage_blobs; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.active_storage_blobs (
    id bigint NOT NULL,
    key character varying NOT NULL,
    filename character varying NOT NULL,
    content_type character varying,
    metadata text,
    service_name character varying NOT NULL,
    byte_size bigint NOT NULL,
    checksum character varying,
    created_at timestamp(6) without time zone NOT NULL
);


--
-- Name: active_storage_blobs_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.active_storage_blobs_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: active_storage_blobs_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.active_storage_blobs_id_seq OWNED BY public.active_storage_blobs.id;


--
-- Name: active_storage_variant_records; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.active_storage_variant_records (
    id bigint NOT NULL,
    blob_id bigint NOT NULL,
    variation_digest character varying NOT NULL
);


--
-- Name: active_storage_variant_records_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.active_storage_variant_records_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: active_storage_variant_records_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.active_storage_variant_records_id_seq OWNED BY public.active_storage_variant_records.id;


--
-- Name: activities; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.activities (
    id bigint NOT NULL,
    trackable_type character varying,
    trackable_id bigint,
    owner_type character varying,
    owner_id bigint,
    subject_type character varying,
    subject_id uuid,
    key character varying,
    parameters jsonb,
    recipient_type character varying,
    recipient_id bigint,
    created_at timestamp(6) without time zone NOT NULL,
    updated_at timestamp(6) without time zone NOT NULL
);


--
-- Name: activities_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.activities_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: activities_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.activities_id_seq OWNED BY public.activities.id;


--
-- Name: admins; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.admins (
    id bigint NOT NULL,
    email character varying DEFAULT ''::character varying NOT NULL,
    encrypted_password character varying DEFAULT ''::character varying NOT NULL,
    reset_password_token character varying,
    reset_password_sent_at timestamp(6) without time zone,
    remember_created_at timestamp(6) without time zone,
    sign_in_count integer DEFAULT 0 NOT NULL,
    current_sign_in_at timestamp(6) without time zone,
    last_sign_in_at timestamp(6) without time zone,
    current_sign_in_ip character varying,
    last_sign_in_ip character varying,
    failed_attempts integer DEFAULT 0 NOT NULL,
    unlock_token character varying,
    locked_at timestamp(6) without time zone,
    created_at timestamp(6) without time zone NOT NULL,
    updated_at timestamp(6) without time zone NOT NULL
);


--
-- Name: admins_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.admins_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: admins_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.admins_id_seq OWNED BY public.admins.id;


--
-- Name: ar_internal_metadata; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.ar_internal_metadata (
    key character varying NOT NULL,
    value character varying,
    created_at timestamp(6) without time zone NOT NULL,
    updated_at timestamp(6) without time zone NOT NULL
);


--
-- Name: assistant_ai_models; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.assistant_ai_models (
    id bigint NOT NULL,
    model_id character varying NOT NULL,
    name character varying NOT NULL,
    provider character varying NOT NULL,
    family character varying,
    model_created_at timestamp(6) without time zone,
    context_window integer,
    max_output_tokens integer,
    knowledge_cutoff date,
    modalities jsonb DEFAULT '{}'::jsonb,
    capabilities jsonb DEFAULT '[]'::jsonb,
    pricing jsonb DEFAULT '{}'::jsonb,
    metadata jsonb DEFAULT '{}'::jsonb,
    created_at timestamp(6) without time zone NOT NULL,
    updated_at timestamp(6) without time zone NOT NULL
);


--
-- Name: assistant_ai_models_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.assistant_ai_models_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: assistant_ai_models_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.assistant_ai_models_id_seq OWNED BY public.assistant_ai_models.id;


--
-- Name: assistant_chats; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.assistant_chats (
    id bigint NOT NULL,
    created_at timestamp(6) without time zone NOT NULL,
    updated_at timestamp(6) without time zone NOT NULL,
    assistant_ai_model_id bigint
);


--
-- Name: assistant_chats_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.assistant_chats_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: assistant_chats_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.assistant_chats_id_seq OWNED BY public.assistant_chats.id;


--
-- Name: assistant_messages; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.assistant_messages (
    id bigint NOT NULL,
    role character varying NOT NULL,
    content text,
    content_raw json,
    thinking_text text,
    thinking_signature text,
    thinking_tokens integer,
    input_tokens integer,
    output_tokens integer,
    cached_tokens integer,
    cache_creation_tokens integer,
    created_at timestamp(6) without time zone NOT NULL,
    updated_at timestamp(6) without time zone NOT NULL,
    assistant_chat_id bigint NOT NULL,
    assistant_ai_model_id bigint,
    assistant_tool_call_id bigint
);


--
-- Name: assistant_messages_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.assistant_messages_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: assistant_messages_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.assistant_messages_id_seq OWNED BY public.assistant_messages.id;


--
-- Name: assistant_tool_calls; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.assistant_tool_calls (
    id bigint NOT NULL,
    tool_call_id character varying NOT NULL,
    name character varying NOT NULL,
    thought_signature character varying,
    arguments jsonb DEFAULT '{}'::jsonb,
    created_at timestamp(6) without time zone NOT NULL,
    updated_at timestamp(6) without time zone NOT NULL,
    assistant_message_id bigint NOT NULL
);


--
-- Name: assistant_tool_calls_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.assistant_tool_calls_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: assistant_tool_calls_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.assistant_tool_calls_id_seq OWNED BY public.assistant_tool_calls.id;


--
-- Name: audits; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.audits (
    id bigint NOT NULL,
    auditable_id integer,
    auditable_type character varying,
    associated_id integer,
    associated_type character varying,
    user_id integer,
    user_type character varying,
    username character varying,
    action character varying,
    audited_changes jsonb,
    version integer DEFAULT 0,
    comment character varying,
    remote_address character varying,
    request_uuid character varying,
    created_at timestamp(6) without time zone
);


--
-- Name: audits_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.audits_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: audits_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.audits_id_seq OWNED BY public.audits.id;


--
-- Name: calendar_attendees; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.calendar_attendees (
    id bigint NOT NULL,
    event_id bigint,
    participant_type character varying,
    participant_id bigint,
    role character varying,
    created_at timestamp(6) without time zone NOT NULL,
    updated_at timestamp(6) without time zone NOT NULL
);


--
-- Name: calendar_attendees_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.calendar_attendees_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: calendar_attendees_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.calendar_attendees_id_seq OWNED BY public.calendar_attendees.id;


--
-- Name: calendar_events; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.calendar_events (
    id bigint NOT NULL,
    owner_type character varying,
    owner_id bigint,
    customer_type character varying,
    customer_id bigint,
    working_hour_id bigint,
    status integer,
    title character varying,
    description text,
    starts_at timestamp(6) without time zone,
    ends_at timestamp(6) without time zone,
    checkin_at timestamp(6) without time zone,
    embedding shared_extensions.vector(1024),
    created_at timestamp(6) without time zone NOT NULL,
    updated_at timestamp(6) without time zone NOT NULL,
    "position" integer,
    list_date date
);


--
-- Name: calendar_events_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.calendar_events_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: calendar_events_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.calendar_events_id_seq OWNED BY public.calendar_events.id;


--
-- Name: calendar_schedules; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.calendar_schedules (
    id bigint NOT NULL,
    owner_type character varying,
    owner_id bigint,
    status integer,
    occurrence integer,
    title character varying,
    description text,
    rrule text,
    starts_at timestamp(6) without time zone,
    ends_at timestamp(6) without time zone,
    created_at timestamp(6) without time zone NOT NULL,
    updated_at timestamp(6) without time zone NOT NULL
);


--
-- Name: calendar_schedules_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.calendar_schedules_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: calendar_schedules_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.calendar_schedules_id_seq OWNED BY public.calendar_schedules.id;


--
-- Name: calendar_working_hours; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.calendar_working_hours (
    id bigint NOT NULL,
    owner_type character varying,
    owner_id bigint,
    wday integer,
    opening integer,
    closing integer,
    slots integer DEFAULT 30,
    timezone character varying DEFAULT 'Asia/Manila'::character varying,
    created_at timestamp(6) without time zone NOT NULL,
    updated_at timestamp(6) without time zone NOT NULL
);


--
-- Name: calendar_working_hours_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.calendar_working_hours_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: calendar_working_hours_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.calendar_working_hours_id_seq OWNED BY public.calendar_working_hours.id;


--
-- Name: contact_records; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.contact_records (
    id bigint NOT NULL,
    type character varying,
    identity character varying,
    title character varying,
    "primary" boolean,
    address_line_1 character varying,
    address_line_2 character varying,
    state character varying,
    city character varying,
    zipcode character varying,
    country_code character varying(3),
    owner_type character varying,
    owner_id bigint,
    created_at timestamp(6) without time zone NOT NULL,
    updated_at timestamp(6) without time zone NOT NULL
);


--
-- Name: contact_records_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.contact_records_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: contact_records_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.contact_records_id_seq OWNED BY public.contact_records.id;


--
-- Name: conversation_records; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.conversation_records (
    id bigint NOT NULL,
    owner_type character varying,
    owner_id bigint,
    channel_type character varying,
    channel_id bigint,
    recipient_type character varying,
    recipient_id bigint,
    status integer,
    state character varying,
    summary text,
    archived_at timestamp(6) without time zone,
    last_message_at timestamp(6) without time zone,
    embedding shared_extensions.vector(1024),
    created_at timestamp(6) without time zone NOT NULL,
    updated_at timestamp(6) without time zone NOT NULL
);


--
-- Name: conversation_records_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.conversation_records_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: conversation_records_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.conversation_records_id_seq OWNED BY public.conversation_records.id;


--
-- Name: conversation_threads; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.conversation_threads (
    id bigint NOT NULL,
    record_id bigint,
    author_type character varying,
    author_id bigint,
    recipient_type character varying,
    recipient_id bigint,
    message_identifier character varying,
    status integer,
    role integer,
    subject character varying,
    body text,
    llm_message_dump text,
    received_at timestamp(6) without time zone,
    sent_at timestamp(6) without time zone,
    read_at timestamp(6) without time zone,
    unsent_at timestamp(6) without time zone,
    removed_at timestamp(6) without time zone,
    created_at timestamp(6) without time zone NOT NULL,
    updated_at timestamp(6) without time zone NOT NULL
);


--
-- Name: conversation_threads_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.conversation_threads_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: conversation_threads_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.conversation_threads_id_seq OWNED BY public.conversation_threads.id;


--
-- Name: customer_records; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.customer_records (
    id bigint NOT NULL,
    code character varying,
    name character varying,
    first_name character varying,
    last_name character varying,
    middle_name character varying,
    name_prefix character varying,
    name_suffix character varying,
    gender integer,
    civil_status integer,
    age integer,
    birth_date date,
    email character varying,
    msisdn character varying,
    address_line_1 character varying,
    address_line_2 character varying,
    state character varying,
    city character varying,
    zipcode character varying,
    country_code character varying(3),
    locale character varying DEFAULT 'en'::character varying,
    timezone character varying DEFAULT 'Asia/Manila'::character varying,
    created_at timestamp(6) without time zone NOT NULL,
    updated_at timestamp(6) without time zone NOT NULL,
    embedding shared_extensions.vector(1024),
    tsv_name tsvector
);


--
-- Name: customer_records_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.customer_records_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: customer_records_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.customer_records_id_seq OWNED BY public.customer_records.id;


--
-- Name: good_job_batches; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.good_job_batches (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    created_at timestamp(6) without time zone NOT NULL,
    updated_at timestamp(6) without time zone NOT NULL,
    description text,
    serialized_properties jsonb,
    on_finish text,
    on_success text,
    on_discard text,
    callback_queue_name text,
    callback_priority integer,
    enqueued_at timestamp(6) without time zone,
    discarded_at timestamp(6) without time zone,
    finished_at timestamp(6) without time zone,
    jobs_finished_at timestamp(6) without time zone
);


--
-- Name: good_job_executions; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.good_job_executions (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    created_at timestamp(6) without time zone NOT NULL,
    updated_at timestamp(6) without time zone NOT NULL,
    active_job_id uuid NOT NULL,
    job_class text,
    queue_name text,
    serialized_params jsonb,
    scheduled_at timestamp(6) without time zone,
    finished_at timestamp(6) without time zone,
    error text,
    error_event smallint,
    error_backtrace text[],
    process_id uuid,
    duration interval
);


--
-- Name: good_job_processes; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.good_job_processes (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    created_at timestamp(6) without time zone NOT NULL,
    updated_at timestamp(6) without time zone NOT NULL,
    state jsonb,
    lock_type smallint
);


--
-- Name: good_job_settings; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.good_job_settings (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    created_at timestamp(6) without time zone NOT NULL,
    updated_at timestamp(6) without time zone NOT NULL,
    key text,
    value jsonb
);


--
-- Name: good_jobs; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.good_jobs (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    queue_name text,
    priority integer,
    serialized_params jsonb,
    scheduled_at timestamp(6) without time zone,
    performed_at timestamp(6) without time zone,
    finished_at timestamp(6) without time zone,
    error text,
    created_at timestamp(6) without time zone NOT NULL,
    updated_at timestamp(6) without time zone NOT NULL,
    active_job_id uuid,
    concurrency_key text,
    cron_key text,
    retried_good_job_id uuid,
    cron_at timestamp(6) without time zone,
    batch_id uuid,
    batch_callback_id uuid,
    is_discrete boolean,
    executions_count integer,
    job_class text,
    error_event smallint,
    labels text[],
    locked_by_id uuid,
    locked_at timestamp(6) without time zone
);


--
-- Name: identities; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.identities (
    id bigint NOT NULL,
    user_type character varying,
    user_id bigint,
    medium integer,
    identifier character varying,
    created_at timestamp(6) without time zone NOT NULL,
    updated_at timestamp(6) without time zone NOT NULL
);


--
-- Name: identities_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.identities_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: identities_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.identities_id_seq OWNED BY public.identities.id;


--
-- Name: org_affiliations; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.org_affiliations (
    id bigint NOT NULL,
    account_id bigint,
    organization_id bigint,
    roles bigint DEFAULT 0 NOT NULL,
    switched_at timestamp(6) without time zone,
    created_at timestamp(6) without time zone NOT NULL,
    updated_at timestamp(6) without time zone NOT NULL
);


--
-- Name: org_affiliations_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.org_affiliations_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: org_affiliations_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.org_affiliations_id_seq OWNED BY public.org_affiliations.id;


--
-- Name: organizations; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.organizations (
    id bigint NOT NULL,
    name character varying,
    tenant_name character varying,
    plan integer,
    status integer,
    addons bigint DEFAULT 0 NOT NULL,
    summary text,
    details text,
    locale character varying DEFAULT 'en'::character varying,
    timezone character varying DEFAULT 'Asia/Manila'::character varying,
    features jsonb,
    created_at timestamp(6) without time zone NOT NULL,
    updated_at timestamp(6) without time zone NOT NULL,
    tsv_name tsvector
);


--
-- Name: organizations_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.organizations_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: organizations_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.organizations_id_seq OWNED BY public.organizations.id;


--
-- Name: patient_accounts; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.patient_accounts (
    id bigint NOT NULL,
    email character varying DEFAULT ''::character varying NOT NULL,
    encrypted_password character varying DEFAULT ''::character varying NOT NULL,
    name character varying,
    first_name character varying,
    last_name character varying,
    middle_name character varying,
    name_prefix character varying,
    name_suffix character varying,
    gender integer,
    civil_status integer,
    locale character varying DEFAULT 'en'::character varying,
    timezone character varying DEFAULT 'Asia/Manila'::character varying,
    reset_password_token character varying,
    reset_password_sent_at timestamp(6) without time zone,
    remember_created_at timestamp(6) without time zone,
    sign_in_count integer DEFAULT 0 NOT NULL,
    current_sign_in_at timestamp(6) without time zone,
    last_sign_in_at timestamp(6) without time zone,
    current_sign_in_ip character varying,
    last_sign_in_ip character varying,
    confirmation_token character varying,
    confirmed_at timestamp(6) without time zone,
    confirmation_sent_at timestamp(6) without time zone,
    unconfirmed_email character varying,
    failed_attempts integer DEFAULT 0 NOT NULL,
    unlock_token character varying,
    locked_at timestamp(6) without time zone,
    created_at timestamp(6) without time zone NOT NULL,
    updated_at timestamp(6) without time zone NOT NULL
);


--
-- Name: patient_accounts_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.patient_accounts_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: patient_accounts_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.patient_accounts_id_seq OWNED BY public.patient_accounts.id;


--
-- Name: patient_clinical_tests; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.patient_clinical_tests (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    record_id uuid,
    name character varying,
    summary text,
    created_at timestamp(6) without time zone NOT NULL,
    updated_at timestamp(6) without time zone NOT NULL
);


--
-- Name: patient_journals; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.patient_journals (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    record_id uuid,
    entry text,
    status integer,
    embedding shared_extensions.vector(1024),
    created_at timestamp(6) without time zone NOT NULL,
    updated_at timestamp(6) without time zone NOT NULL
);


--
-- Name: patient_permissions; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.patient_permissions (
    id bigint NOT NULL,
    account_id bigint,
    record_id uuid,
    provider_id bigint,
    status integer,
    requested_at timestamp(6) without time zone,
    granted_at timestamp(6) without time zone,
    revoked_at timestamp(6) without time zone,
    created_at timestamp(6) without time zone NOT NULL,
    updated_at timestamp(6) without time zone NOT NULL
);


--
-- Name: patient_permissions_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.patient_permissions_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: patient_permissions_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.patient_permissions_id_seq OWNED BY public.patient_permissions.id;


--
-- Name: patient_records; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.patient_records (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    account_id bigint,
    code character varying,
    name character varying,
    first_name character varying,
    last_name character varying,
    middle_name character varying,
    name_prefix character varying,
    name_suffix character varying,
    gender integer,
    civil_status integer,
    age integer,
    email character varying,
    msisdn character varying,
    address_line_1 character varying,
    address_line_2 character varying,
    state character varying,
    city character varying,
    zipcode character varying,
    country_code character varying(3),
    citizenship character varying,
    birth_date date,
    locale character varying DEFAULT 'en'::character varying,
    timezone character varying DEFAULT 'Asia/Manila'::character varying,
    created_at timestamp(6) without time zone NOT NULL,
    updated_at timestamp(6) without time zone NOT NULL,
    embedding shared_extensions.vector(1024),
    tsv_name tsvector
);


--
-- Name: practitioner_accounts; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.practitioner_accounts (
    id bigint NOT NULL,
    email character varying DEFAULT ''::character varying NOT NULL,
    encrypted_password character varying DEFAULT ''::character varying NOT NULL,
    name character varying,
    first_name character varying,
    last_name character varying,
    middle_name character varying,
    name_prefix character varying,
    name_suffix character varying,
    gender integer,
    civil_status integer,
    locale character varying DEFAULT 'en'::character varying,
    timezone character varying DEFAULT 'Asia/Manila'::character varying,
    reset_password_token character varying,
    reset_password_sent_at timestamp(6) without time zone,
    remember_created_at timestamp(6) without time zone,
    sign_in_count integer DEFAULT 0 NOT NULL,
    current_sign_in_at timestamp(6) without time zone,
    last_sign_in_at timestamp(6) without time zone,
    current_sign_in_ip character varying,
    last_sign_in_ip character varying,
    confirmation_token character varying,
    confirmed_at timestamp(6) without time zone,
    confirmation_sent_at timestamp(6) without time zone,
    unconfirmed_email character varying,
    failed_attempts integer DEFAULT 0 NOT NULL,
    unlock_token character varying,
    locked_at timestamp(6) without time zone,
    features jsonb,
    created_at timestamp(6) without time zone NOT NULL,
    updated_at timestamp(6) without time zone NOT NULL
);


--
-- Name: practitioner_accounts_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.practitioner_accounts_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: practitioner_accounts_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.practitioner_accounts_id_seq OWNED BY public.practitioner_accounts.id;


--
-- Name: practitioner_organizations; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.practitioner_organizations (
    id bigint NOT NULL,
    name character varying,
    summary text,
    details text,
    locale character varying DEFAULT 'en'::character varying,
    timezone character varying DEFAULT 'Asia/Manila'::character varying,
    created_at timestamp(6) without time zone NOT NULL,
    updated_at timestamp(6) without time zone NOT NULL
);


--
-- Name: practitioner_organizations_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.practitioner_organizations_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: practitioner_organizations_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.practitioner_organizations_id_seq OWNED BY public.practitioner_organizations.id;


--
-- Name: practitioner_records; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.practitioner_records (
    id bigint NOT NULL,
    organization_id bigint,
    account_id bigint,
    role integer,
    name character varying,
    first_name character varying,
    last_name character varying,
    middle_name character varying,
    name_prefix character varying,
    name_suffix character varying,
    gender integer,
    civil_status integer,
    citizenship character varying,
    birth_date date,
    locale character varying DEFAULT 'en'::character varying,
    timezone character varying DEFAULT 'Asia/Manila'::character varying,
    summary text,
    details text,
    created_at timestamp(6) without time zone NOT NULL,
    updated_at timestamp(6) without time zone NOT NULL
);


--
-- Name: practitioner_records_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.practitioner_records_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: practitioner_records_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.practitioner_records_id_seq OWNED BY public.practitioner_records.id;


--
-- Name: provider_profiles; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.provider_profiles (
    id bigint NOT NULL,
    account_id bigint,
    status integer,
    roles bigint DEFAULT 0 NOT NULL,
    code character varying,
    name character varying,
    first_name character varying,
    last_name character varying,
    middle_name character varying,
    name_prefix character varying,
    name_suffix character varying,
    gender integer,
    birth_date date,
    locale character varying DEFAULT 'en'::character varying,
    timezone character varying DEFAULT 'Asia/Manila'::character varying,
    created_at timestamp(6) without time zone NOT NULL,
    updated_at timestamp(6) without time zone NOT NULL,
    embedding shared_extensions.vector(1024),
    tsv_name tsvector
);


--
-- Name: provider_profiles_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.provider_profiles_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: provider_profiles_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.provider_profiles_id_seq OWNED BY public.provider_profiles.id;


--
-- Name: schema_migrations; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.schema_migrations (
    version character varying NOT NULL
);


--
-- Name: accounts id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.accounts ALTER COLUMN id SET DEFAULT nextval('public.accounts_id_seq'::regclass);


--
-- Name: active_storage_attachments id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.active_storage_attachments ALTER COLUMN id SET DEFAULT nextval('public.active_storage_attachments_id_seq'::regclass);


--
-- Name: active_storage_blobs id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.active_storage_blobs ALTER COLUMN id SET DEFAULT nextval('public.active_storage_blobs_id_seq'::regclass);


--
-- Name: active_storage_variant_records id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.active_storage_variant_records ALTER COLUMN id SET DEFAULT nextval('public.active_storage_variant_records_id_seq'::regclass);


--
-- Name: activities id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.activities ALTER COLUMN id SET DEFAULT nextval('public.activities_id_seq'::regclass);


--
-- Name: admins id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.admins ALTER COLUMN id SET DEFAULT nextval('public.admins_id_seq'::regclass);


--
-- Name: assistant_ai_models id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.assistant_ai_models ALTER COLUMN id SET DEFAULT nextval('public.assistant_ai_models_id_seq'::regclass);


--
-- Name: assistant_chats id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.assistant_chats ALTER COLUMN id SET DEFAULT nextval('public.assistant_chats_id_seq'::regclass);


--
-- Name: assistant_messages id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.assistant_messages ALTER COLUMN id SET DEFAULT nextval('public.assistant_messages_id_seq'::regclass);


--
-- Name: assistant_tool_calls id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.assistant_tool_calls ALTER COLUMN id SET DEFAULT nextval('public.assistant_tool_calls_id_seq'::regclass);


--
-- Name: audits id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.audits ALTER COLUMN id SET DEFAULT nextval('public.audits_id_seq'::regclass);


--
-- Name: calendar_attendees id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.calendar_attendees ALTER COLUMN id SET DEFAULT nextval('public.calendar_attendees_id_seq'::regclass);


--
-- Name: calendar_events id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.calendar_events ALTER COLUMN id SET DEFAULT nextval('public.calendar_events_id_seq'::regclass);


--
-- Name: calendar_schedules id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.calendar_schedules ALTER COLUMN id SET DEFAULT nextval('public.calendar_schedules_id_seq'::regclass);


--
-- Name: calendar_working_hours id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.calendar_working_hours ALTER COLUMN id SET DEFAULT nextval('public.calendar_working_hours_id_seq'::regclass);


--
-- Name: contact_records id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.contact_records ALTER COLUMN id SET DEFAULT nextval('public.contact_records_id_seq'::regclass);


--
-- Name: conversation_records id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.conversation_records ALTER COLUMN id SET DEFAULT nextval('public.conversation_records_id_seq'::regclass);


--
-- Name: conversation_threads id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.conversation_threads ALTER COLUMN id SET DEFAULT nextval('public.conversation_threads_id_seq'::regclass);


--
-- Name: customer_records id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.customer_records ALTER COLUMN id SET DEFAULT nextval('public.customer_records_id_seq'::regclass);


--
-- Name: identities id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.identities ALTER COLUMN id SET DEFAULT nextval('public.identities_id_seq'::regclass);


--
-- Name: org_affiliations id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.org_affiliations ALTER COLUMN id SET DEFAULT nextval('public.org_affiliations_id_seq'::regclass);


--
-- Name: organizations id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.organizations ALTER COLUMN id SET DEFAULT nextval('public.organizations_id_seq'::regclass);


--
-- Name: patient_accounts id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.patient_accounts ALTER COLUMN id SET DEFAULT nextval('public.patient_accounts_id_seq'::regclass);


--
-- Name: patient_permissions id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.patient_permissions ALTER COLUMN id SET DEFAULT nextval('public.patient_permissions_id_seq'::regclass);


--
-- Name: practitioner_accounts id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.practitioner_accounts ALTER COLUMN id SET DEFAULT nextval('public.practitioner_accounts_id_seq'::regclass);


--
-- Name: practitioner_organizations id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.practitioner_organizations ALTER COLUMN id SET DEFAULT nextval('public.practitioner_organizations_id_seq'::regclass);


--
-- Name: practitioner_records id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.practitioner_records ALTER COLUMN id SET DEFAULT nextval('public.practitioner_records_id_seq'::regclass);


--
-- Name: provider_profiles id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.provider_profiles ALTER COLUMN id SET DEFAULT nextval('public.provider_profiles_id_seq'::regclass);


--
-- Name: accounts accounts_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.accounts
    ADD CONSTRAINT accounts_pkey PRIMARY KEY (id);


--
-- Name: active_storage_attachments active_storage_attachments_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.active_storage_attachments
    ADD CONSTRAINT active_storage_attachments_pkey PRIMARY KEY (id);


--
-- Name: active_storage_blobs active_storage_blobs_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.active_storage_blobs
    ADD CONSTRAINT active_storage_blobs_pkey PRIMARY KEY (id);


--
-- Name: active_storage_variant_records active_storage_variant_records_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.active_storage_variant_records
    ADD CONSTRAINT active_storage_variant_records_pkey PRIMARY KEY (id);


--
-- Name: activities activities_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.activities
    ADD CONSTRAINT activities_pkey PRIMARY KEY (id);


--
-- Name: admins admins_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.admins
    ADD CONSTRAINT admins_pkey PRIMARY KEY (id);


--
-- Name: ar_internal_metadata ar_internal_metadata_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.ar_internal_metadata
    ADD CONSTRAINT ar_internal_metadata_pkey PRIMARY KEY (key);


--
-- Name: assistant_ai_models assistant_ai_models_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.assistant_ai_models
    ADD CONSTRAINT assistant_ai_models_pkey PRIMARY KEY (id);


--
-- Name: assistant_chats assistant_chats_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.assistant_chats
    ADD CONSTRAINT assistant_chats_pkey PRIMARY KEY (id);


--
-- Name: assistant_messages assistant_messages_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.assistant_messages
    ADD CONSTRAINT assistant_messages_pkey PRIMARY KEY (id);


--
-- Name: assistant_tool_calls assistant_tool_calls_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.assistant_tool_calls
    ADD CONSTRAINT assistant_tool_calls_pkey PRIMARY KEY (id);


--
-- Name: audits audits_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.audits
    ADD CONSTRAINT audits_pkey PRIMARY KEY (id);


--
-- Name: calendar_attendees calendar_attendees_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.calendar_attendees
    ADD CONSTRAINT calendar_attendees_pkey PRIMARY KEY (id);


--
-- Name: calendar_events calendar_events_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.calendar_events
    ADD CONSTRAINT calendar_events_pkey PRIMARY KEY (id);


--
-- Name: calendar_schedules calendar_schedules_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.calendar_schedules
    ADD CONSTRAINT calendar_schedules_pkey PRIMARY KEY (id);


--
-- Name: calendar_working_hours calendar_working_hours_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.calendar_working_hours
    ADD CONSTRAINT calendar_working_hours_pkey PRIMARY KEY (id);


--
-- Name: contact_records contact_records_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.contact_records
    ADD CONSTRAINT contact_records_pkey PRIMARY KEY (id);


--
-- Name: conversation_records conversation_records_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.conversation_records
    ADD CONSTRAINT conversation_records_pkey PRIMARY KEY (id);


--
-- Name: conversation_threads conversation_threads_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.conversation_threads
    ADD CONSTRAINT conversation_threads_pkey PRIMARY KEY (id);


--
-- Name: customer_records customer_records_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.customer_records
    ADD CONSTRAINT customer_records_pkey PRIMARY KEY (id);


--
-- Name: good_job_batches good_job_batches_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.good_job_batches
    ADD CONSTRAINT good_job_batches_pkey PRIMARY KEY (id);


--
-- Name: good_job_executions good_job_executions_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.good_job_executions
    ADD CONSTRAINT good_job_executions_pkey PRIMARY KEY (id);


--
-- Name: good_job_processes good_job_processes_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.good_job_processes
    ADD CONSTRAINT good_job_processes_pkey PRIMARY KEY (id);


--
-- Name: good_job_settings good_job_settings_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.good_job_settings
    ADD CONSTRAINT good_job_settings_pkey PRIMARY KEY (id);


--
-- Name: good_jobs good_jobs_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.good_jobs
    ADD CONSTRAINT good_jobs_pkey PRIMARY KEY (id);


--
-- Name: identities identities_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.identities
    ADD CONSTRAINT identities_pkey PRIMARY KEY (id);


--
-- Name: org_affiliations org_affiliations_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.org_affiliations
    ADD CONSTRAINT org_affiliations_pkey PRIMARY KEY (id);


--
-- Name: organizations organizations_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.organizations
    ADD CONSTRAINT organizations_pkey PRIMARY KEY (id);


--
-- Name: patient_accounts patient_accounts_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.patient_accounts
    ADD CONSTRAINT patient_accounts_pkey PRIMARY KEY (id);


--
-- Name: patient_clinical_tests patient_clinical_tests_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.patient_clinical_tests
    ADD CONSTRAINT patient_clinical_tests_pkey PRIMARY KEY (id);


--
-- Name: patient_journals patient_journals_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.patient_journals
    ADD CONSTRAINT patient_journals_pkey PRIMARY KEY (id);


--
-- Name: patient_permissions patient_permissions_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.patient_permissions
    ADD CONSTRAINT patient_permissions_pkey PRIMARY KEY (id);


--
-- Name: patient_records patient_records_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.patient_records
    ADD CONSTRAINT patient_records_pkey PRIMARY KEY (id);


--
-- Name: practitioner_accounts practitioner_accounts_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.practitioner_accounts
    ADD CONSTRAINT practitioner_accounts_pkey PRIMARY KEY (id);


--
-- Name: practitioner_organizations practitioner_organizations_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.practitioner_organizations
    ADD CONSTRAINT practitioner_organizations_pkey PRIMARY KEY (id);


--
-- Name: practitioner_records practitioner_records_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.practitioner_records
    ADD CONSTRAINT practitioner_records_pkey PRIMARY KEY (id);


--
-- Name: provider_profiles provider_profiles_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.provider_profiles
    ADD CONSTRAINT provider_profiles_pkey PRIMARY KEY (id);


--
-- Name: schema_migrations schema_migrations_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.schema_migrations
    ADD CONSTRAINT schema_migrations_pkey PRIMARY KEY (version);


--
-- Name: associated_index; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX associated_index ON public.audits USING btree (associated_type, associated_id);


--
-- Name: auditable_index; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX auditable_index ON public.audits USING btree (auditable_type, auditable_id, version);


--
-- Name: customer_records_search_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX customer_records_search_idx ON public.customer_records USING bm25 (id, name, email, msisdn, address_line_1, address_line_2, state, city, country_code) WITH (key_field=id);


--
-- Name: index_accounts_on_confirmation_token; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_accounts_on_confirmation_token ON public.accounts USING btree (confirmation_token);


--
-- Name: index_accounts_on_email; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_accounts_on_email ON public.accounts USING btree (email);


--
-- Name: index_accounts_on_reset_password_token; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_accounts_on_reset_password_token ON public.accounts USING btree (reset_password_token);


--
-- Name: index_accounts_on_status; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_accounts_on_status ON public.accounts USING btree (status);


--
-- Name: index_accounts_on_unlock_token; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_accounts_on_unlock_token ON public.accounts USING btree (unlock_token);


--
-- Name: index_active_storage_attachments_on_blob_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_active_storage_attachments_on_blob_id ON public.active_storage_attachments USING btree (blob_id);


--
-- Name: index_active_storage_attachments_uniqueness; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_active_storage_attachments_uniqueness ON public.active_storage_attachments USING btree (record_type, record_id, name, blob_id);


--
-- Name: index_active_storage_blobs_on_key; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_active_storage_blobs_on_key ON public.active_storage_blobs USING btree (key);


--
-- Name: index_active_storage_variant_records_uniqueness; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_active_storage_variant_records_uniqueness ON public.active_storage_variant_records USING btree (blob_id, variation_digest);


--
-- Name: index_activities_on_owner; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_activities_on_owner ON public.activities USING btree (owner_type, owner_id);


--
-- Name: index_activities_on_owner_id_and_owner_type; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_activities_on_owner_id_and_owner_type ON public.activities USING btree (owner_id, owner_type);


--
-- Name: index_activities_on_recipient; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_activities_on_recipient ON public.activities USING btree (recipient_type, recipient_id);


--
-- Name: index_activities_on_recipient_id_and_recipient_type; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_activities_on_recipient_id_and_recipient_type ON public.activities USING btree (recipient_id, recipient_type);


--
-- Name: index_activities_on_subject; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_activities_on_subject ON public.activities USING btree (subject_type, subject_id);


--
-- Name: index_activities_on_trackable; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_activities_on_trackable ON public.activities USING btree (trackable_type, trackable_id);


--
-- Name: index_activities_on_trackable_id_and_trackable_type; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_activities_on_trackable_id_and_trackable_type ON public.activities USING btree (trackable_id, trackable_type);


--
-- Name: index_admins_on_email; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_admins_on_email ON public.admins USING btree (email);


--
-- Name: index_admins_on_reset_password_token; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_admins_on_reset_password_token ON public.admins USING btree (reset_password_token);


--
-- Name: index_admins_on_unlock_token; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_admins_on_unlock_token ON public.admins USING btree (unlock_token);


--
-- Name: index_assistant_ai_models_on_capabilities; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_assistant_ai_models_on_capabilities ON public.assistant_ai_models USING gin (capabilities);


--
-- Name: index_assistant_ai_models_on_family; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_assistant_ai_models_on_family ON public.assistant_ai_models USING btree (family);


--
-- Name: index_assistant_ai_models_on_modalities; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_assistant_ai_models_on_modalities ON public.assistant_ai_models USING gin (modalities);


--
-- Name: index_assistant_ai_models_on_provider; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_assistant_ai_models_on_provider ON public.assistant_ai_models USING btree (provider);


--
-- Name: index_assistant_ai_models_on_provider_and_model_id; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_assistant_ai_models_on_provider_and_model_id ON public.assistant_ai_models USING btree (provider, model_id);


--
-- Name: index_assistant_chats_on_assistant_ai_model_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_assistant_chats_on_assistant_ai_model_id ON public.assistant_chats USING btree (assistant_ai_model_id);


--
-- Name: index_assistant_messages_on_assistant_ai_model_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_assistant_messages_on_assistant_ai_model_id ON public.assistant_messages USING btree (assistant_ai_model_id);


--
-- Name: index_assistant_messages_on_assistant_chat_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_assistant_messages_on_assistant_chat_id ON public.assistant_messages USING btree (assistant_chat_id);


--
-- Name: index_assistant_messages_on_assistant_tool_call_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_assistant_messages_on_assistant_tool_call_id ON public.assistant_messages USING btree (assistant_tool_call_id);


--
-- Name: index_assistant_messages_on_created_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_assistant_messages_on_created_at ON public.assistant_messages USING btree (created_at);


--
-- Name: index_assistant_messages_on_role; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_assistant_messages_on_role ON public.assistant_messages USING btree (role);


--
-- Name: index_assistant_tool_calls_on_assistant_message_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_assistant_tool_calls_on_assistant_message_id ON public.assistant_tool_calls USING btree (assistant_message_id);


--
-- Name: index_assistant_tool_calls_on_name; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_assistant_tool_calls_on_name ON public.assistant_tool_calls USING btree (name);


--
-- Name: index_assistant_tool_calls_on_tool_call_id; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_assistant_tool_calls_on_tool_call_id ON public.assistant_tool_calls USING btree (tool_call_id);


--
-- Name: index_audits_on_created_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_audits_on_created_at ON public.audits USING btree (created_at);


--
-- Name: index_audits_on_request_uuid; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_audits_on_request_uuid ON public.audits USING btree (request_uuid);


--
-- Name: index_calendar_attendees_on_event_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_calendar_attendees_on_event_id ON public.calendar_attendees USING btree (event_id);


--
-- Name: index_calendar_attendees_on_participant; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_calendar_attendees_on_participant ON public.calendar_attendees USING btree (participant_type, participant_id);


--
-- Name: index_calendar_events_on_customer; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_calendar_events_on_customer ON public.calendar_events USING btree (customer_type, customer_id);


--
-- Name: index_calendar_events_on_embedding; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_calendar_events_on_embedding ON public.calendar_events USING ivfflat (embedding shared_extensions.vector_cosine_ops);


--
-- Name: index_calendar_events_on_list_date; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_calendar_events_on_list_date ON public.calendar_events USING btree (list_date);


--
-- Name: index_calendar_events_on_owner; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_calendar_events_on_owner ON public.calendar_events USING btree (owner_type, owner_id);


--
-- Name: index_calendar_events_on_starts_at_and_ends_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_calendar_events_on_starts_at_and_ends_at ON public.calendar_events USING btree (starts_at, ends_at);


--
-- Name: index_calendar_events_on_status; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_calendar_events_on_status ON public.calendar_events USING btree (status);


--
-- Name: index_calendar_events_on_working_hour_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_calendar_events_on_working_hour_id ON public.calendar_events USING btree (working_hour_id);


--
-- Name: index_calendar_schedules_on_ends_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_calendar_schedules_on_ends_at ON public.calendar_schedules USING btree (ends_at);


--
-- Name: index_calendar_schedules_on_occurrence; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_calendar_schedules_on_occurrence ON public.calendar_schedules USING btree (occurrence);


--
-- Name: index_calendar_schedules_on_owner; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_calendar_schedules_on_owner ON public.calendar_schedules USING btree (owner_type, owner_id);


--
-- Name: index_calendar_schedules_on_starts_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_calendar_schedules_on_starts_at ON public.calendar_schedules USING btree (starts_at);


--
-- Name: index_calendar_schedules_on_status; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_calendar_schedules_on_status ON public.calendar_schedules USING btree (status);


--
-- Name: index_calendar_working_hours_on_closing; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_calendar_working_hours_on_closing ON public.calendar_working_hours USING btree (closing);


--
-- Name: index_calendar_working_hours_on_opening; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_calendar_working_hours_on_opening ON public.calendar_working_hours USING btree (opening);


--
-- Name: index_calendar_working_hours_on_owner; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_calendar_working_hours_on_owner ON public.calendar_working_hours USING btree (owner_type, owner_id);


--
-- Name: index_calendar_working_hours_on_wday; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_calendar_working_hours_on_wday ON public.calendar_working_hours USING btree (wday);


--
-- Name: index_contact_records_on_identity; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_contact_records_on_identity ON public.contact_records USING btree (identity);


--
-- Name: index_contact_records_on_owner; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_contact_records_on_owner ON public.contact_records USING btree (owner_type, owner_id);


--
-- Name: index_contact_records_on_type; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_contact_records_on_type ON public.contact_records USING btree (type);


--
-- Name: index_conversation_records_on_archived_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_conversation_records_on_archived_at ON public.conversation_records USING btree (archived_at);


--
-- Name: index_conversation_records_on_channel; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_conversation_records_on_channel ON public.conversation_records USING btree (channel_type, channel_id);


--
-- Name: index_conversation_records_on_created_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_conversation_records_on_created_at ON public.conversation_records USING btree (created_at);


--
-- Name: index_conversation_records_on_last_message_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_conversation_records_on_last_message_at ON public.conversation_records USING btree (last_message_at);


--
-- Name: index_conversation_records_on_owner; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_conversation_records_on_owner ON public.conversation_records USING btree (owner_type, owner_id);


--
-- Name: index_conversation_records_on_recipient; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_conversation_records_on_recipient ON public.conversation_records USING btree (recipient_type, recipient_id);


--
-- Name: index_conversation_records_on_status; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_conversation_records_on_status ON public.conversation_records USING btree (status);


--
-- Name: index_conversation_threads_on_author; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_conversation_threads_on_author ON public.conversation_threads USING btree (author_type, author_id);


--
-- Name: index_conversation_threads_on_created_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_conversation_threads_on_created_at ON public.conversation_threads USING btree (created_at);


--
-- Name: index_conversation_threads_on_message_identifier; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_conversation_threads_on_message_identifier ON public.conversation_threads USING btree (message_identifier);


--
-- Name: index_conversation_threads_on_recipient; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_conversation_threads_on_recipient ON public.conversation_threads USING btree (recipient_type, recipient_id);


--
-- Name: index_conversation_threads_on_record_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_conversation_threads_on_record_id ON public.conversation_threads USING btree (record_id);


--
-- Name: index_conversation_threads_on_role; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_conversation_threads_on_role ON public.conversation_threads USING btree (role);


--
-- Name: index_conversation_threads_on_sent_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_conversation_threads_on_sent_at ON public.conversation_threads USING btree (sent_at);


--
-- Name: index_conversation_threads_on_status; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_conversation_threads_on_status ON public.conversation_threads USING btree (status);


--
-- Name: index_customer_records_on_birth_date; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_customer_records_on_birth_date ON public.customer_records USING btree (birth_date);


--
-- Name: index_customer_records_on_code; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_customer_records_on_code ON public.customer_records USING btree (code);


--
-- Name: index_customer_records_on_created_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_customer_records_on_created_at ON public.customer_records USING btree (created_at);


--
-- Name: index_customer_records_on_email; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_customer_records_on_email ON public.customer_records USING btree (email);


--
-- Name: index_customer_records_on_embedding; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_customer_records_on_embedding ON public.customer_records USING ivfflat (embedding shared_extensions.vector_cosine_ops);


--
-- Name: index_customer_records_on_msisdn; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_customer_records_on_msisdn ON public.customer_records USING btree (msisdn);


--
-- Name: index_customer_records_on_tsv_name; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_customer_records_on_tsv_name ON public.customer_records USING gin (tsv_name);


--
-- Name: index_customer_records_on_updated_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_customer_records_on_updated_at ON public.customer_records USING btree (updated_at);


--
-- Name: index_good_job_executions_on_active_job_id_and_created_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_good_job_executions_on_active_job_id_and_created_at ON public.good_job_executions USING btree (active_job_id, created_at);


--
-- Name: index_good_job_executions_on_process_id_and_created_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_good_job_executions_on_process_id_and_created_at ON public.good_job_executions USING btree (process_id, created_at);


--
-- Name: index_good_job_jobs_for_candidate_lookup; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_good_job_jobs_for_candidate_lookup ON public.good_jobs USING btree (priority, created_at) WHERE (finished_at IS NULL);


--
-- Name: index_good_job_settings_on_key; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_good_job_settings_on_key ON public.good_job_settings USING btree (key);


--
-- Name: index_good_jobs_jobs_on_finished_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_good_jobs_jobs_on_finished_at ON public.good_jobs USING btree (finished_at) WHERE ((retried_good_job_id IS NULL) AND (finished_at IS NOT NULL));


--
-- Name: index_good_jobs_jobs_on_priority_created_at_when_unfinished; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_good_jobs_jobs_on_priority_created_at_when_unfinished ON public.good_jobs USING btree (priority DESC NULLS LAST, created_at) WHERE (finished_at IS NULL);


--
-- Name: index_good_jobs_on_active_job_id_and_created_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_good_jobs_on_active_job_id_and_created_at ON public.good_jobs USING btree (active_job_id, created_at);


--
-- Name: index_good_jobs_on_batch_callback_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_good_jobs_on_batch_callback_id ON public.good_jobs USING btree (batch_callback_id) WHERE (batch_callback_id IS NOT NULL);


--
-- Name: index_good_jobs_on_batch_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_good_jobs_on_batch_id ON public.good_jobs USING btree (batch_id) WHERE (batch_id IS NOT NULL);


--
-- Name: index_good_jobs_on_concurrency_key_and_created_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_good_jobs_on_concurrency_key_and_created_at ON public.good_jobs USING btree (concurrency_key, created_at);


--
-- Name: index_good_jobs_on_concurrency_key_when_unfinished; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_good_jobs_on_concurrency_key_when_unfinished ON public.good_jobs USING btree (concurrency_key) WHERE (finished_at IS NULL);


--
-- Name: index_good_jobs_on_cron_key_and_created_at_cond; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_good_jobs_on_cron_key_and_created_at_cond ON public.good_jobs USING btree (cron_key, created_at) WHERE (cron_key IS NOT NULL);


--
-- Name: index_good_jobs_on_cron_key_and_cron_at_cond; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_good_jobs_on_cron_key_and_cron_at_cond ON public.good_jobs USING btree (cron_key, cron_at) WHERE (cron_key IS NOT NULL);


--
-- Name: index_good_jobs_on_labels; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_good_jobs_on_labels ON public.good_jobs USING gin (labels) WHERE (labels IS NOT NULL);


--
-- Name: index_good_jobs_on_locked_by_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_good_jobs_on_locked_by_id ON public.good_jobs USING btree (locked_by_id) WHERE (locked_by_id IS NOT NULL);


--
-- Name: index_good_jobs_on_priority_scheduled_at_unfinished_unlocked; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_good_jobs_on_priority_scheduled_at_unfinished_unlocked ON public.good_jobs USING btree (priority, scheduled_at) WHERE ((finished_at IS NULL) AND (locked_by_id IS NULL));


--
-- Name: index_good_jobs_on_queue_name_and_scheduled_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_good_jobs_on_queue_name_and_scheduled_at ON public.good_jobs USING btree (queue_name, scheduled_at) WHERE (finished_at IS NULL);


--
-- Name: index_good_jobs_on_scheduled_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_good_jobs_on_scheduled_at ON public.good_jobs USING btree (scheduled_at) WHERE (finished_at IS NULL);


--
-- Name: index_identities_on_medium_and_identifier; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_identities_on_medium_and_identifier ON public.identities USING btree (medium, identifier);


--
-- Name: index_identities_on_user; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_identities_on_user ON public.identities USING btree (user_type, user_id);


--
-- Name: index_on_contact_records_polymorphic_identity; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_on_contact_records_polymorphic_identity ON public.contact_records USING btree (type, owner_type, identity);


--
-- Name: index_on_contact_records_polymorphic_primary; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_on_contact_records_polymorphic_primary ON public.contact_records USING btree (type, owner_type, owner_id, "primary");


--
-- Name: index_org_affiliations_on_account_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_org_affiliations_on_account_id ON public.org_affiliations USING btree (account_id);


--
-- Name: index_org_affiliations_on_organization_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_org_affiliations_on_organization_id ON public.org_affiliations USING btree (organization_id);


--
-- Name: index_org_affiliations_on_roles; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_org_affiliations_on_roles ON public.org_affiliations USING btree (roles);


--
-- Name: index_organizations_on_addons; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_organizations_on_addons ON public.organizations USING btree (addons);


--
-- Name: index_organizations_on_plan; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_organizations_on_plan ON public.organizations USING btree (plan);


--
-- Name: index_organizations_on_status; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_organizations_on_status ON public.organizations USING btree (status);


--
-- Name: index_organizations_on_tenant_name; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_organizations_on_tenant_name ON public.organizations USING btree (tenant_name);


--
-- Name: index_organizations_on_tsv_name; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_organizations_on_tsv_name ON public.organizations USING gin (tsv_name);


--
-- Name: index_patient_accounts_on_confirmation_token; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_patient_accounts_on_confirmation_token ON public.patient_accounts USING btree (confirmation_token);


--
-- Name: index_patient_accounts_on_email; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_patient_accounts_on_email ON public.patient_accounts USING btree (email);


--
-- Name: index_patient_accounts_on_reset_password_token; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_patient_accounts_on_reset_password_token ON public.patient_accounts USING btree (reset_password_token);


--
-- Name: index_patient_accounts_on_unlock_token; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_patient_accounts_on_unlock_token ON public.patient_accounts USING btree (unlock_token);


--
-- Name: index_patient_clinical_tests_on_record_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_patient_clinical_tests_on_record_id ON public.patient_clinical_tests USING btree (record_id);


--
-- Name: index_patient_journals_on_record_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_patient_journals_on_record_id ON public.patient_journals USING btree (record_id);


--
-- Name: index_patient_journals_on_status; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_patient_journals_on_status ON public.patient_journals USING btree (status);


--
-- Name: index_patient_permissions_on_account_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_patient_permissions_on_account_id ON public.patient_permissions USING btree (account_id);


--
-- Name: index_patient_permissions_on_provider_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_patient_permissions_on_provider_id ON public.patient_permissions USING btree (provider_id);


--
-- Name: index_patient_permissions_on_record_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_patient_permissions_on_record_id ON public.patient_permissions USING btree (record_id);


--
-- Name: index_patient_permissions_on_status; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_patient_permissions_on_status ON public.patient_permissions USING btree (status);


--
-- Name: index_patient_records_on_account_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_patient_records_on_account_id ON public.patient_records USING btree (account_id);


--
-- Name: index_patient_records_on_birth_date; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_patient_records_on_birth_date ON public.patient_records USING btree (birth_date);


--
-- Name: index_patient_records_on_code; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_patient_records_on_code ON public.patient_records USING btree (code);


--
-- Name: index_patient_records_on_created_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_patient_records_on_created_at ON public.patient_records USING btree (created_at);


--
-- Name: index_patient_records_on_email; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_patient_records_on_email ON public.patient_records USING btree (email);


--
-- Name: index_patient_records_on_embedding; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_patient_records_on_embedding ON public.patient_records USING ivfflat (embedding shared_extensions.vector_cosine_ops);


--
-- Name: index_patient_records_on_msisdn; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_patient_records_on_msisdn ON public.patient_records USING btree (msisdn);


--
-- Name: index_patient_records_on_tsv_name; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_patient_records_on_tsv_name ON public.patient_records USING gin (tsv_name);


--
-- Name: index_patient_records_on_updated_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_patient_records_on_updated_at ON public.patient_records USING btree (updated_at);


--
-- Name: index_practitioner_accounts_on_confirmation_token; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_practitioner_accounts_on_confirmation_token ON public.practitioner_accounts USING btree (confirmation_token);


--
-- Name: index_practitioner_accounts_on_email; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_practitioner_accounts_on_email ON public.practitioner_accounts USING btree (email);


--
-- Name: index_practitioner_accounts_on_reset_password_token; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_practitioner_accounts_on_reset_password_token ON public.practitioner_accounts USING btree (reset_password_token);


--
-- Name: index_practitioner_accounts_on_unlock_token; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_practitioner_accounts_on_unlock_token ON public.practitioner_accounts USING btree (unlock_token);


--
-- Name: index_practitioner_records_on_account_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_practitioner_records_on_account_id ON public.practitioner_records USING btree (account_id);


--
-- Name: index_practitioner_records_on_organization_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_practitioner_records_on_organization_id ON public.practitioner_records USING btree (organization_id);


--
-- Name: index_practitioner_records_on_role; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_practitioner_records_on_role ON public.practitioner_records USING btree (role);


--
-- Name: index_provider_profiles_on_account_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_provider_profiles_on_account_id ON public.provider_profiles USING btree (account_id);


--
-- Name: index_provider_profiles_on_code; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_provider_profiles_on_code ON public.provider_profiles USING btree (code);


--
-- Name: index_provider_profiles_on_embedding; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_provider_profiles_on_embedding ON public.provider_profiles USING ivfflat (embedding shared_extensions.vector_cosine_ops);


--
-- Name: index_provider_profiles_on_roles; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_provider_profiles_on_roles ON public.provider_profiles USING btree (roles);


--
-- Name: index_provider_profiles_on_status; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_provider_profiles_on_status ON public.provider_profiles USING btree (status);


--
-- Name: index_provider_profiles_on_tsv_name; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_provider_profiles_on_tsv_name ON public.provider_profiles USING gin (tsv_name);


--
-- Name: user_index; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX user_index ON public.audits USING btree (user_id, user_type);


--
-- Name: customer_records tsvectorupdate; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER tsvectorupdate BEFORE INSERT OR UPDATE ON public.customer_records FOR EACH ROW EXECUTE FUNCTION tsvector_update_trigger('tsv_name', 'pg_catalog.english', 'name');


--
-- Name: patient_records tsvectorupdate; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER tsvectorupdate BEFORE INSERT OR UPDATE ON public.patient_records FOR EACH ROW EXECUTE FUNCTION tsvector_update_trigger('tsv_name', 'pg_catalog.english', 'name');


--
-- Name: provider_profiles tsvectorupdate; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER tsvectorupdate BEFORE INSERT OR UPDATE ON public.provider_profiles FOR EACH ROW EXECUTE FUNCTION tsvector_update_trigger('tsv_name', 'pg_catalog.english', 'name');


--
-- Name: assistant_messages fk_rails_410e66ee7b; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.assistant_messages
    ADD CONSTRAINT fk_rails_410e66ee7b FOREIGN KEY (assistant_chat_id) REFERENCES public.assistant_chats(id);


--
-- Name: assistant_messages fk_rails_8516794484; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.assistant_messages
    ADD CONSTRAINT fk_rails_8516794484 FOREIGN KEY (assistant_tool_call_id) REFERENCES public.assistant_tool_calls(id);


--
-- Name: assistant_tool_calls fk_rails_85d7f14855; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.assistant_tool_calls
    ADD CONSTRAINT fk_rails_85d7f14855 FOREIGN KEY (assistant_message_id) REFERENCES public.assistant_messages(id);


--
-- Name: active_storage_variant_records fk_rails_993965df05; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.active_storage_variant_records
    ADD CONSTRAINT fk_rails_993965df05 FOREIGN KEY (blob_id) REFERENCES public.active_storage_blobs(id);


--
-- Name: active_storage_attachments fk_rails_c3b3935057; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.active_storage_attachments
    ADD CONSTRAINT fk_rails_c3b3935057 FOREIGN KEY (blob_id) REFERENCES public.active_storage_blobs(id);


--
-- Name: assistant_messages fk_rails_ef4300402f; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.assistant_messages
    ADD CONSTRAINT fk_rails_ef4300402f FOREIGN KEY (assistant_ai_model_id) REFERENCES public.assistant_ai_models(id);


--
-- Name: assistant_chats fk_rails_f4cf45d7cc; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.assistant_chats
    ADD CONSTRAINT fk_rails_f4cf45d7cc FOREIGN KEY (assistant_ai_model_id) REFERENCES public.assistant_ai_models(id);


--
-- PostgreSQL database dump complete
--

\unrestrict CN4C7RMHimsXDTNSwSbAiaYE80wyYwhu9Nina3eJZL2XnUsh0hDvwAOPaBcpXR8

SET search_path TO public,shared_extensions,paradedb;

INSERT INTO "schema_migrations" (version) VALUES
('20260301214250'),
('20260301131707'),
('20260223082056'),
('20260223082055'),
('20260223082054'),
('20260223082053'),
('20260223082052'),
('20260222101518'),
('20250421121425'),
('20250417142617'),
('20250417114112'),
('20250402214608'),
('20250326142829'),
('20250326135645'),
('20250326133251'),
('20250326131653'),
('20250326130602'),
('20250326111240'),
('20250325041107'),
('20250324013754'),
('20250311113200'),
('20250311001135'),
('20250309221909'),
('20250309054523'),
('20250309054207'),
('20250309054001'),
('20250309053953'),
('20250308115235'),
('20250308114338'),
('20250308105559'),
('20250308105451'),
('20250308104707'),
('20250308103940'),
('20250308094443'),
('20250308093319'),
('20250308085551'),
('20250308083814');

