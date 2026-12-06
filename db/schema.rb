# This file is auto-generated from the current state of the database. Instead
# of editing this file, please use the migrations feature of Active Record to
# incrementally modify your database, and then regenerate this schema definition.
#
# This file is the source Rails uses to define your schema when running `bin/rails
# db:schema:load`. When creating a new database, `bin/rails db:schema:load` tends to
# be faster and is potentially less error prone than running all of your
# migrations from scratch. Old migrations may fail to apply correctly if those
# migrations use external dependencies or application code.
#
# It's strongly recommended that you check this file into your version control system.

ActiveRecord::Schema[7.0].define(version: 2026_12_03_100100) do
  # These are extensions that must be enabled in order to support this database
  enable_extension "pg_stat_statements"
  enable_extension "pg_trgm"
  enable_extension "pgcrypto"
  enable_extension "plpgsql"
  enable_extension "vector"

  create_table "active_storage_attachments", force: :cascade do |t|
    t.string "name", null: false
    t.string "record_type", null: false
    t.bigint "record_id", null: false
    t.bigint "blob_id", null: false
    t.datetime "created_at", null: false
    t.index ["blob_id"], name: "index_active_storage_attachments_on_blob_id"
    t.index ["record_type", "record_id", "name", "blob_id"], name: "index_active_storage_attachments_uniqueness", unique: true
  end

  create_table "active_storage_blobs", force: :cascade do |t|
    t.string "key", null: false
    t.string "filename", null: false
    t.string "content_type"
    t.text "metadata"
    t.string "service_name", null: false
    t.bigint "byte_size", null: false
    t.string "checksum"
    t.datetime "created_at", null: false
    t.index ["key"], name: "index_active_storage_blobs_on_key", unique: true
  end

  create_table "active_storage_variant_records", force: :cascade do |t|
    t.bigint "blob_id", null: false
    t.string "variation_digest", null: false
    t.index ["blob_id", "variation_digest"], name: "index_active_storage_variant_records_uniqueness", unique: true
  end

  create_table "ai_evidence_usages", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.datetime "used_at"
    t.string "feature_type"
    t.integer "usage_count"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["user_id"], name: "index_ai_evidence_usages_on_user_id"
  end

  create_table "alchemy_attachments", force: :cascade do |t|
    t.string "name"
    t.string "file_name"
    t.string "file_mime_type"
    t.integer "file_size"
    t.integer "creator_id"
    t.integer "updater_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "file_uid"
    t.index ["creator_id"], name: "index_alchemy_attachments_on_creator_id"
    t.index ["file_uid"], name: "index_alchemy_attachments_on_file_uid"
    t.index ["updater_id"], name: "index_alchemy_attachments_on_updater_id"
  end

  create_table "alchemy_elements", force: :cascade do |t|
    t.string "name"
    t.integer "position"
    t.boolean "public", default: true, null: false
    t.boolean "folded", default: false, null: false
    t.boolean "unique", default: false, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.integer "creator_id"
    t.integer "updater_id"
    t.integer "parent_element_id"
    t.boolean "fixed", default: false, null: false
    t.bigint "page_version_id", null: false
    t.index ["creator_id"], name: "index_alchemy_elements_on_creator_id"
    t.index ["fixed"], name: "index_alchemy_elements_on_fixed"
    t.index ["page_version_id", "parent_element_id"], name: "idx_alchemy_elements_on_page_version_id_and_parent_element_id"
    t.index ["page_version_id", "position"], name: "idx_alchemy_elements_on_page_version_id_and_position"
    t.index ["page_version_id"], name: "index_alchemy_elements_on_page_version_id"
    t.index ["updater_id"], name: "index_alchemy_elements_on_updater_id"
  end

  create_table "alchemy_elements_alchemy_pages", id: false, force: :cascade do |t|
    t.integer "element_id"
    t.integer "page_id"
    t.index ["element_id"], name: "index_alchemy_elements_alchemy_pages_on_element_id"
    t.index ["page_id"], name: "index_alchemy_elements_alchemy_pages_on_page_id"
  end

  create_table "alchemy_folded_pages", force: :cascade do |t|
    t.integer "page_id", null: false
    t.integer "user_id", null: false
    t.boolean "folded", default: false, null: false
    t.index ["page_id", "user_id"], name: "index_alchemy_folded_pages_on_page_id_and_user_id", unique: true
  end

  create_table "alchemy_ingredients", force: :cascade do |t|
    t.bigint "element_id", null: false
    t.string "type", null: false
    t.string "role", null: false
    t.text "value"
    t.jsonb "data", default: {}
    t.string "related_object_type"
    t.integer "related_object_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["element_id", "role"], name: "index_alchemy_ingredients_on_element_id_and_role", unique: true
    t.index ["element_id"], name: "index_alchemy_ingredients_on_element_id"
    t.index ["related_object_id", "related_object_type"], name: "idx_alchemy_ingredient_relation"
    t.index ["type"], name: "index_alchemy_ingredients_on_type"
  end

  create_table "alchemy_languages", force: :cascade do |t|
    t.string "name"
    t.string "language_code"
    t.string "frontpage_name"
    t.string "page_layout", default: "intro"
    t.boolean "public", default: false, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.integer "creator_id"
    t.integer "updater_id"
    t.boolean "default", default: false, null: false
    t.string "country_code", default: "", null: false
    t.bigint "site_id", null: false
    t.string "locale"
    t.index ["creator_id"], name: "index_alchemy_languages_on_creator_id"
    t.index ["language_code", "country_code"], name: "index_alchemy_languages_on_language_code_and_country_code"
    t.index ["language_code"], name: "index_alchemy_languages_on_language_code"
    t.index ["site_id"], name: "index_alchemy_languages_on_site_id"
    t.index ["updater_id"], name: "index_alchemy_languages_on_updater_id"
  end

  create_table "alchemy_legacy_page_urls", force: :cascade do |t|
    t.string "urlname", null: false
    t.integer "page_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["page_id"], name: "index_alchemy_legacy_page_urls_on_page_id"
    t.index ["urlname"], name: "index_alchemy_legacy_page_urls_on_urlname"
  end

  create_table "alchemy_nodes", force: :cascade do |t|
    t.string "name"
    t.string "title"
    t.string "url"
    t.boolean "nofollow", default: false, null: false
    t.boolean "external", default: false, null: false
    t.boolean "folded", default: false, null: false
    t.integer "parent_id"
    t.integer "lft", null: false
    t.integer "rgt", null: false
    t.integer "depth", default: 0, null: false
    t.bigint "page_id"
    t.bigint "language_id", null: false
    t.integer "creator_id"
    t.integer "updater_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "menu_type", null: false
    t.index ["creator_id"], name: "index_alchemy_nodes_on_creator_id"
    t.index ["language_id"], name: "index_alchemy_nodes_on_language_id"
    t.index ["lft"], name: "index_alchemy_nodes_on_lft"
    t.index ["page_id"], name: "index_alchemy_nodes_on_page_id"
    t.index ["parent_id"], name: "index_alchemy_nodes_on_parent_id"
    t.index ["rgt"], name: "index_alchemy_nodes_on_rgt"
    t.index ["updater_id"], name: "index_alchemy_nodes_on_updater_id"
  end

  create_table "alchemy_page_mutexes", force: :cascade do |t|
    t.bigint "page_id", null: false
    t.datetime "created_at", precision: nil
    t.index ["page_id"], name: "index_alchemy_page_mutexes_on_page_id", unique: true
  end

  create_table "alchemy_page_versions", force: :cascade do |t|
    t.bigint "page_id", null: false
    t.datetime "public_on", precision: nil
    t.datetime "public_until", precision: nil
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["page_id"], name: "index_alchemy_page_versions_on_page_id"
    t.index ["public_on", "public_until"], name: "index_alchemy_page_versions_on_public_on_and_public_until"
  end

  create_table "alchemy_pages", force: :cascade do |t|
    t.string "name"
    t.string "urlname"
    t.string "title"
    t.string "language_code"
    t.boolean "language_root", default: false, null: false
    t.string "page_layout"
    t.text "meta_keywords"
    t.text "meta_description"
    t.integer "lft"
    t.integer "rgt"
    t.integer "parent_id"
    t.integer "depth"
    t.integer "locked_by"
    t.boolean "restricted", default: false, null: false
    t.boolean "robot_index", default: true, null: false
    t.boolean "robot_follow", default: true, null: false
    t.boolean "sitemap", default: true, null: false
    t.boolean "layoutpage", default: false, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.integer "creator_id"
    t.integer "updater_id"
    t.bigint "language_id", null: false
    t.datetime "published_at", precision: nil
    t.datetime "locked_at", precision: nil
    t.boolean "searchable", default: true, null: false
    t.index ["creator_id"], name: "index_alchemy_pages_on_creator_id"
    t.index ["language_id"], name: "index_alchemy_pages_on_language_id"
    t.index ["locked_at", "locked_by"], name: "index_alchemy_pages_on_locked_at_and_locked_by"
    t.index ["parent_id", "lft"], name: "index_pages_on_parent_id_and_lft"
    t.index ["rgt"], name: "index_alchemy_pages_on_rgt"
    t.index ["updater_id"], name: "index_alchemy_pages_on_updater_id"
    t.index ["urlname"], name: "index_pages_on_urlname"
  end

  create_table "alchemy_picture_descriptions", force: :cascade do |t|
    t.bigint "picture_id", null: false
    t.bigint "language_id", null: false
    t.text "text"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["language_id"], name: "index_alchemy_picture_descriptions_on_language_id"
    t.index ["picture_id", "language_id"], name: "alchemy_picture_descriptions_on_picture_id_and_language_id", unique: true
    t.index ["picture_id"], name: "index_alchemy_picture_descriptions_on_picture_id"
  end

  create_table "alchemy_picture_thumbs", force: :cascade do |t|
    t.bigint "picture_id", null: false
    t.string "signature", null: false
    t.text "uid", null: false
    t.index ["picture_id"], name: "index_alchemy_picture_thumbs_on_picture_id"
    t.index ["signature"], name: "index_alchemy_picture_thumbs_on_signature", unique: true
  end

  create_table "alchemy_pictures", force: :cascade do |t|
    t.string "name"
    t.string "image_file_name"
    t.integer "image_file_width"
    t.integer "image_file_height"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.integer "creator_id"
    t.integer "updater_id"
    t.string "upload_hash"
    t.string "image_file_uid"
    t.integer "image_file_size"
    t.string "image_file_format"
    t.index ["creator_id"], name: "index_alchemy_pictures_on_creator_id"
    t.index ["image_file_name"], name: "index_alchemy_pictures_on_image_file_name"
    t.index ["name"], name: "index_alchemy_pictures_on_name"
    t.index ["updater_id"], name: "index_alchemy_pictures_on_updater_id"
  end

  create_table "alchemy_sites", force: :cascade do |t|
    t.string "host"
    t.string "name"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.boolean "public", default: false, null: false
    t.text "aliases"
    t.boolean "redirect_to_primary_host", default: false, null: false
    t.index ["host", "public"], name: "alchemy_sites_public_hosts_idx"
    t.index ["host"], name: "index_alchemy_sites_on_host"
  end

  create_table "book_briefs", force: :cascade do |t|
    t.string "book_brief_id", limit: 20, null: false
    t.bigint "book_id", null: false
    t.string "corpus", null: false
    t.text "brief_text", null: false
    t.integer "version", default: 1, null: false
    t.boolean "active", default: false, null: false
    t.date "effective_date", null: false
    t.string "status", default: "draft", null: false
    t.bigint "updated_by_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["active", "book_id", "corpus"], name: "index_book_briefs_on_active_and_book_id_and_corpus"
    t.index ["book_brief_id", "version"], name: "index_book_briefs_on_book_brief_id_and_version", unique: true
    t.index ["book_brief_id"], name: "index_book_briefs_one_active_per_brief", unique: true, where: "active"
    t.index ["book_id", "corpus"], name: "index_book_briefs_one_active_per_book_corpus", unique: true, where: "active"
    t.index ["updated_by_id"], name: "index_book_briefs_on_updated_by_id"
    t.check_constraint "active = (status::text = 'active'::text)", name: "book_briefs_active_matches_status_check"
    t.check_constraint "book_brief_id::text ~ '^BB-[0-9]{3,}$'::text", name: "book_briefs_id_format_check"
    t.check_constraint "corpus::text = ANY (ARRAY['Hebrew OT'::character varying::text, 'Greek OT/LXX'::character varying::text, 'Greek NT'::character varying::text, 'Quran'::character varying::text])", name: "book_briefs_corpus_check"
    t.check_constraint "status::text = ANY (ARRAY['active'::character varying::text, 'retired'::character varying::text, 'draft'::character varying::text])", name: "book_briefs_status_check"
    t.check_constraint "version >= 1", name: "book_briefs_version_check"
  end

  create_table "books", force: :cascade do |t|
    t.text "code", null: false
    t.text "std_name", null: false
    t.text "description"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["code"], name: "index_books_on_code", unique: true
  end

  create_table "bot_groups", force: :cascade do |t|
    t.string "code", limit: 10, null: false
    t.string "name", limit: 100, null: false
    t.text "description"
    t.string "role"
    t.string "scopes", default: [], null: false, array: true
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["code"], name: "index_bot_groups_on_code", unique: true
    t.check_constraint "code::text ~ '^[A-Z][A-Z0-9]{1,9}$'::text", name: "bot_groups_code_check"
    t.check_constraint "role IS NULL OR (role::text = ANY (ARRAY['Lexicon'::character varying, 'Book Owner'::character varying, 'Translator'::character varying, 'Rules Checker'::character varying, 'Judge'::character varying, 'Manager'::character varying]::text[]))", name: "bot_groups_role_check"
  end

  create_table "canon_books", force: :cascade do |t|
    t.bigint "canon_id", null: false
    t.bigint "book_id", null: false
    t.integer "seq_no", null: false
    t.boolean "included_bool", default: true, null: false
    t.text "description"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["book_id"], name: "index_canon_books_on_book_id"
    t.index ["canon_id"], name: "index_canon_books_on_canon_id"
  end

  create_table "canon_text_contents", force: :cascade do |t|
    t.uuid "text_content_id", null: false
    t.bigint "canon_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["canon_id"], name: "index_canon_text_contents_on_canon_id"
    t.index ["text_content_id", "canon_id"], name: "index_canon_text_contents_on_text_content_id_and_canon_id", unique: true
    t.index ["text_content_id"], name: "index_canon_text_contents_on_text_content_id"
  end

  create_table "canonical_source_texts", id: false, force: :cascade do |t|
    t.string "source_code", limit: 50, null: false
    t.string "book_code", limit: 10, null: false
    t.integer "chapter_number", null: false
    t.string "verse_number", limit: 10, null: false
    t.text "canonical_text", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["source_code", "book_code", "chapter_number", "verse_number"], name: "index_canonical_source_texts_unique", unique: true
  end

  create_table "canons", force: :cascade do |t|
    t.text "code", null: false
    t.text "name", null: false
    t.text "description"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["code"], name: "index_canons_on_code", unique: true
  end

  create_table "challenges", force: :cascade do |t|
    t.text "text", null: false
    t.string "status", default: "pending"
    t.bigint "claim_id", null: false
    t.bigint "user_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "evidence_id", null: false
    t.index ["claim_id", "user_id"], name: "index_challenges_on_claim_id_and_user_id"
    t.index ["claim_id"], name: "index_challenges_on_claim_id"
    t.index ["evidence_id"], name: "index_challenges_on_evidence_id"
    t.index ["status"], name: "index_challenges_on_status"
    t.index ["user_id"], name: "index_challenges_on_user_id"
  end

  create_table "chargebee_billings", force: :cascade do |t|
    t.string "chargebee_id", null: false
    t.bigint "user_id", null: false
    t.bigint "chargebee_subscription_id", null: false
    t.string "plan_name"
    t.datetime "purchase_date"
    t.datetime "ending_date"
    t.string "status"
    t.decimal "amount", precision: 10, scale: 2
    t.string "currency"
    t.text "description"
    t.jsonb "metadata"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["chargebee_id"], name: "index_chargebee_billings_on_chargebee_id", unique: true
    t.index ["chargebee_subscription_id"], name: "index_chargebee_billings_on_chargebee_subscription_id"
    t.index ["purchase_date"], name: "index_chargebee_billings_on_purchase_date"
    t.index ["status"], name: "index_chargebee_billings_on_status"
    t.index ["user_id"], name: "index_chargebee_billings_on_user_id"
  end

  create_table "chargebee_plans", force: :cascade do |t|
    t.string "chargebee_id"
    t.string "name"
    t.text "description"
    t.decimal "price"
    t.string "billing_cycle"
    t.string "status"
    t.jsonb "metadata"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "chargebee_item_price_id"
  end

  create_table "chargebee_subscriptions", force: :cascade do |t|
    t.string "chargebee_id"
    t.bigint "user_id", null: false
    t.bigint "chargebee_plan_id", null: false
    t.string "status"
    t.datetime "current_term_start"
    t.datetime "current_term_end"
    t.datetime "trial_start"
    t.datetime "trial_end"
    t.jsonb "metadata"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["chargebee_plan_id"], name: "index_chargebee_subscriptions_on_chargebee_plan_id"
    t.index ["user_id"], name: "index_chargebee_subscriptions_on_user_id"
  end

  create_table "claims", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.text "content"
    t.string "result"
    t.text "reasoning"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "state", default: "draft", null: false
    t.boolean "publish", default: false, null: false
    t.string "primary_sources", default: [], array: true
    t.string "secondary_sources", default: [], array: true
    t.boolean "fact", default: false
    t.boolean "published", default: false
    t.vector "content_embedding", limit: 3072
    t.string "normalized_content_hash"
    t.text "normalized_content"
    t.text "tradition_hashes"
    t.index ["normalized_content"], name: "index_claims_on_normalized_content"
    t.index ["normalized_content_hash", "user_id"], name: "index_claims_on_normalized_content_hash_and_user_id"
    t.index ["normalized_content_hash"], name: "index_claims_on_normalized_content_hash"
    t.index ["user_id"], name: "index_claims_on_user_id"
  end

  create_table "comments", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.string "commentable_type", null: false
    t.bigint "commentable_id", null: false
    t.text "content", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["commentable_type", "commentable_id"], name: "index_comments_on_commentable"
    t.index ["user_id"], name: "index_comments_on_user_id"
  end

  create_table "conversation_messages", force: :cascade do |t|
    t.bigint "conversation_id", null: false
    t.string "role", null: false
    t.text "content", null: false
    t.integer "position", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.text "forensic_content"
    t.index ["conversation_id", "position"], name: "index_conversation_messages_on_conversation_id_and_position", unique: true
    t.index ["conversation_id"], name: "index_conversation_messages_on_conversation_id"
  end

  create_table "conversation_summaries", force: :cascade do |t|
    t.bigint "conversation_id", null: false
    t.text "content", null: false
    t.integer "position", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["conversation_id", "position"], name: "index_conversation_summaries_on_conversation_id_and_position", unique: true
    t.index ["conversation_id"], name: "index_conversation_summaries_on_conversation_id"
  end

  create_table "conversations", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.string "topic", null: false
    t.text "summary"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.text "rolling_summary"
    t.datetime "last_summary_update_at"
    t.integer "message_count_since_summary"
    t.index ["user_id"], name: "index_conversations_on_user_id"
  end

  create_table "corpus_sources", force: :cascade do |t|
    t.string "corpus_sources_id", limit: 20, null: false
    t.string "corpus", null: false
    t.bigint "source_id", null: false
    t.integer "version", default: 1, null: false
    t.boolean "active", default: false, null: false
    t.date "effective_date", null: false
    t.string "status", default: "draft", null: false
    t.bigint "updated_by_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["active", "corpus"], name: "index_corpus_sources_on_active_and_corpus"
    t.index ["corpus", "source_id"], name: "index_corpus_sources_one_active_per_corpus_source", unique: true, where: "active"
    t.index ["corpus_sources_id", "version"], name: "index_corpus_sources_on_corpus_sources_id_and_version", unique: true
    t.index ["corpus_sources_id"], name: "index_corpus_sources_one_active_per_id", unique: true, where: "active"
    t.index ["source_id"], name: "index_corpus_sources_on_source_id"
    t.index ["updated_by_id"], name: "index_corpus_sources_on_updated_by_id"
    t.check_constraint "active = (status::text = 'active'::text)", name: "corpus_sources_active_matches_status_check"
    t.check_constraint "corpus::text = ANY (ARRAY['Hebrew OT'::character varying::text, 'Greek OT/LXX'::character varying::text, 'Greek NT'::character varying::text, 'Quran'::character varying::text])", name: "corpus_sources_corpus_check"
    t.check_constraint "corpus_sources_id::text ~ '^CS-[0-9]{3,}$'::text", name: "corpus_sources_id_format_check"
    t.check_constraint "status::text = ANY (ARRAY['active'::character varying::text, 'retired'::character varying::text, 'draft'::character varying::text])", name: "corpus_sources_status_check"
    t.check_constraint "version >= 1", name: "corpus_sources_version_check"
  end

  create_table "decision_trails", force: :cascade do |t|
    t.string "decision_id", limit: 20, null: false
    t.bigint "translation_run_id", null: false
    t.string "bot_name", null: false
    t.integer "round_number", null: false
    t.string "output_type", null: false
    t.text "output_text", null: false
    t.string "rule_ids_cited", default: [], null: false, array: true
    t.string "confidence"
    t.datetime "created_at", default: -> { "now()" }, null: false
    t.string "client_request_id", limit: 100
    t.string "recorded_by", limit: 100
    t.index ["bot_name"], name: "index_decision_trails_on_bot_name"
    t.index ["decision_id"], name: "index_decision_trails_on_decision_id", unique: true
    t.index ["translation_run_id", "bot_name", "round_number", "client_request_id"], name: "index_decision_trails_on_run_bot_round_request", unique: true
    t.index ["translation_run_id", "round_number", "bot_name"], name: "index_decision_trails_on_run_round_bot"
    t.check_constraint "bot_name::text = ANY (ARRAY['Lexicon'::character varying::text, 'Book Owner'::character varying::text, 'Translator'::character varying::text, 'Rules Checker'::character varying::text, 'Judge'::character varying::text])", name: "decision_trails_bot_name_check"
    t.check_constraint "btrim(output_text) <> ''::text", name: "decision_trails_output_text_check"
    t.check_constraint "client_request_id IS NULL OR btrim(client_request_id::text) <> ''::text", name: "decision_trails_client_request_id_check"
    t.check_constraint "confidence IS NULL OR (confidence::text = ANY (ARRAY['high'::character varying::text, 'medium'::character varying::text, 'low'::character varying::text]))", name: "decision_trails_confidence_check"
    t.check_constraint "decision_id::text ~ '^DT-[0-9]{3,}$'::text", name: "decision_trails_id_format_check"
    t.check_constraint "output_type::text = ANY (ARRAY['word_file'::character varying::text, 'context_note'::character varying::text, 'draft'::character varying::text, 'review'::character varying::text, 'ruling'::character varying::text, 'escalation'::character varying::text])", name: "decision_trails_output_type_check"
    t.check_constraint "recorded_by IS NULL OR btrim(recorded_by::text) <> ''::text", name: "decision_trails_recorded_by_check"
    t.check_constraint "round_number >= 1", name: "decision_trails_round_check"
  end

  create_table "dictionary_entries", force: :cascade do |t|
    t.integer "line_number", null: false
    t.text "word", null: false
    t.text "lang", null: false
    t.string "lang_code", limit: 16, null: false
    t.string "pos", limit: 64, null: false
    t.text "etymology_number"
    t.text "etymology_text"
    t.text "source"
    t.text "original_title"
    t.integer "senses_count", default: 0, null: false
    t.text "raw_json", null: false
    t.jsonb "payload", default: {}, null: false
    t.string "raw_sha256", limit: 64, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index "lower(word) text_pattern_ops", name: "index_dictionary_entries_on_lower_word_pattern"
    t.index ["lang_code", "pos"], name: "index_dictionary_entries_on_lang_code_and_pos"
    t.index ["lang_code", "word"], name: "index_dictionary_entries_on_lang_code_and_word"
    t.index ["line_number"], name: "index_dictionary_entries_on_line_number", unique: true
    t.index ["payload"], name: "index_dictionary_entries_on_payload_gin", opclass: :jsonb_path_ops, using: :gin
    t.index ["pos"], name: "index_dictionary_entries_on_pos"
    t.index ["raw_sha256"], name: "index_dictionary_entries_on_raw_sha256"
    t.index ["word", "id"], name: "index_dictionary_entries_on_word_and_id"
    t.index ["word"], name: "index_dictionary_entries_on_word_pattern", opclass: :text_pattern_ops
    t.index ["word"], name: "index_dictionary_entries_on_word_trgm", opclass: :gin_trgm_ops, using: :gin
  end

  create_table "directions", force: :cascade do |t|
    t.text "code", null: false
    t.text "name", null: false
    t.text "description"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["code"], name: "index_directions_on_code", unique: true
  end

  create_table "evidences", force: :cascade do |t|
    t.bigint "claim_id", null: false
    t.text "content"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.integer "sources", default: [], array: true
    t.string "verse_reference"
    t.text "original_text"
    t.text "translation"
    t.text "explanation"
    t.string "historical_event"
    t.text "description"
    t.text "relevance"
    t.string "term"
    t.text "definition"
    t.text "etymology"
    t.text "usage_context"
    t.text "premise"
    t.text "reasoning"
    t.text "conclusion"
    t.string "logical_form"
    t.text "normalized_content"
    t.index ["claim_id"], name: "index_evidences_on_claim_id"
    t.index ["normalized_content"], name: "index_evidences_on_normalized_content"
    t.index ["sources"], name: "index_evidences_on_sources", using: :gin
  end

  create_table "follows", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.bigint "followed_user", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["user_id", "followed_user"], name: "index_follows_on_user_id_and_followed_user", unique: true
    t.index ["user_id"], name: "index_follows_on_user_id"
  end

  create_table "genre_types", force: :cascade do |t|
    t.string "code", limit: 50, null: false
    t.string "label", null: false
    t.text "description"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["code"], name: "index_genre_types_on_code", unique: true
  end

  create_table "grok_bot_connections", force: :cascade do |t|
    t.string "name", null: false
    t.text "description"
    t.boolean "enabled", default: true, null: false
    t.string "token_digest", limit: 64, null: false
    t.string "token_prefix", limit: 16, null: false
    t.string "scopes", default: [], null: false, array: true
    t.bigint "created_by_id"
    t.datetime "token_generated_at", null: false
    t.datetime "last_used_at"
    t.string "last_used_ip"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "bot_name"
    t.bigint "bot_group_id"
    t.index ["bot_group_id"], name: "index_grok_bot_connections_on_bot_group_id"
    t.index ["created_by_id"], name: "index_grok_bot_connections_on_created_by_id"
    t.index ["token_digest"], name: "index_grok_bot_connections_on_token_digest", unique: true
    t.check_constraint "bot_name IS NULL OR (bot_name::text = ANY (ARRAY['Lexicon'::character varying::text, 'Book Owner'::character varying::text, 'Translator'::character varying::text, 'Rules Checker'::character varying::text, 'Judge'::character varying::text, 'Manager'::character varying::text]))", name: "grok_bot_connections_bot_name_check"
  end

  create_table "grok_bot_tool_calls", force: :cascade do |t|
    t.bigint "grok_bot_connection_id", null: false
    t.string "tool_name", null: false
    t.jsonb "arguments", default: {}, null: false
    t.string "status", null: false
    t.text "error_message"
    t.integer "result_count"
    t.integer "duration_ms", null: false
    t.string "remote_ip"
    t.datetime "created_at", null: false
    t.index ["grok_bot_connection_id", "created_at"], name: "index_grok_bot_tool_calls_on_connection_and_created_at"
  end

  create_table "group_memberships", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.bigint "group_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["group_id"], name: "index_group_memberships_on_group_id"
    t.index ["user_id", "group_id"], name: "index_group_memberships_on_user_id_and_group_id", unique: true
    t.index ["user_id"], name: "index_group_memberships_on_user_id"
  end

  create_table "groups", force: :cascade do |t|
    t.string "name", null: false
    t.text "description"
    t.bigint "leader_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["leader_id"], name: "index_groups_on_leader_id"
    t.index ["name"], name: "index_groups_on_name"
  end

  create_table "gutentag_taggings", id: :serial, force: :cascade do |t|
    t.integer "tag_id", null: false
    t.integer "taggable_id", null: false
    t.string "taggable_type", null: false
    t.datetime "created_at", precision: nil, null: false
    t.datetime "updated_at", precision: nil, null: false
    t.index ["tag_id"], name: "index_gutentag_taggings_on_tag_id"
    t.index ["taggable_type", "taggable_id", "tag_id"], name: "unique_taggings", unique: true
    t.index ["taggable_type", "taggable_id"], name: "index_gutentag_taggings_on_taggable_type_and_taggable_id"
  end

  create_table "gutentag_tags", id: :serial, force: :cascade do |t|
    t.string "name", null: false
    t.datetime "created_at", precision: nil, null: false
    t.datetime "updated_at", precision: nil, null: false
    t.integer "taggings_count", default: 0, null: false
    t.index ["name"], name: "index_gutentag_tags_on_name", unique: true
    t.index ["taggings_count"], name: "index_gutentag_tags_on_taggings_count"
  end

  create_table "languages", force: :cascade do |t|
    t.text "code", null: false
    t.text "name", null: false
    t.text "description"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "direction_id"
    t.text "script"
    t.text "font_stack"
    t.boolean "has_joining", default: false
    t.boolean "uses_diacritics", default: false
    t.boolean "has_cantillation", default: false
    t.boolean "has_ayah_markers", default: false
    t.boolean "native_digits", default: false
    t.text "unicode_normalization", default: "NFC"
    t.text "shaping_engine"
    t.boolean "punctuation_mirroring", default: false
    t.index ["code"], name: "index_languages_on_code", unique: true
    t.index ["direction_id"], name: "index_languages_on_direction_id"
  end

  create_table "likes", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.string "likeable_type", null: false
    t.bigint "likeable_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["likeable_type", "likeable_id"], name: "index_likes_on_likeable"
    t.index ["user_id", "likeable_type", "likeable_id"], name: "index_likes_on_user_and_likeable", unique: true
    t.index ["user_id"], name: "index_likes_on_user_id"
  end

  create_table "name_mappings", force: :cascade do |t|
    t.string "internal_id", null: false
    t.string "jewish"
    t.string "christian"
    t.string "muslim"
    t.string "actual"
    t.string "ethiopian"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["actual"], name: "index_name_mappings_on_actual"
    t.index ["christian"], name: "index_name_mappings_on_christian"
    t.index ["ethiopian"], name: "index_name_mappings_on_ethiopian"
    t.index ["internal_id"], name: "index_name_mappings_on_internal_id", unique: true
    t.index ["jewish"], name: "index_name_mappings_on_jewish"
    t.index ["muslim"], name: "index_name_mappings_on_muslim"
  end

  create_table "notifications", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.bigint "actor_id"
    t.string "key", null: false
    t.string "notifiable_type"
    t.bigint "notifiable_id"
    t.text "message"
    t.datetime "read_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["actor_id"], name: "index_notifications_on_actor_id"
    t.index ["notifiable_type", "notifiable_id"], name: "index_notifications_on_notifiable_type_and_notifiable_id"
    t.index ["user_id", "read_at"], name: "index_notifications_on_user_id_and_read_at"
    t.index ["user_id"], name: "index_notifications_on_user_id"
  end

  create_table "party_types", force: :cascade do |t|
    t.string "code", limit: 50, null: false
    t.string "label", null: false
    t.text "description"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["code"], name: "index_party_types_on_code", unique: true
  end

  create_table "peers", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.bigint "peer_id", null: false
    t.string "status", default: "pending", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["peer_id"], name: "index_peers_on_peer_id"
    t.index ["user_id", "peer_id"], name: "index_peers_on_user_id_and_peer_id", unique: true
    t.index ["user_id"], name: "index_peers_on_user_id"
  end

  create_table "reasonings", force: :cascade do |t|
    t.string "source", null: false
    t.text "response"
    t.string "result"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.boolean "primary_source", default: false
    t.string "reasonable_type"
    t.bigint "reasonable_id"
    t.text "normalized_content"
    t.index ["normalized_content"], name: "index_reasonings_on_normalized_content"
    t.index ["reasonable_type", "reasonable_id", "source"], name: "index_reasonings_on_reasonable_and_source", unique: true
  end

  create_table "rules", force: :cascade do |t|
    t.string "rule_id", limit: 30, null: false
    t.text "rule_text", null: false
    t.string "corpus_scope", null: false
    t.integer "version", default: 1, null: false
    t.boolean "active", default: false, null: false
    t.date "effective_date", null: false
    t.string "status", default: "draft", null: false
    t.bigint "updated_by_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["active", "corpus_scope"], name: "index_rules_on_active_and_corpus_scope"
    t.index ["rule_id", "version"], name: "index_rules_on_rule_id_and_version", unique: true
    t.index ["rule_id"], name: "index_rules_one_active_per_rule_id", unique: true, where: "active"
    t.index ["updated_by_id"], name: "index_rules_on_updated_by_id"
    t.check_constraint "active = (status::text = 'active'::text)", name: "rules_active_matches_status_check"
    t.check_constraint "corpus_scope::text = 'Hebrew OT'::text AND rule_id::text ~ '^R-HEB-[0-9]{3,}$'::text OR corpus_scope::text = 'Greek OT/LXX'::text AND rule_id::text ~ '^R-LXX-[0-9]{3,}$'::text OR corpus_scope::text = 'Greek NT'::text AND rule_id::text ~ '^R-GNT-[0-9]{3,}$'::text OR corpus_scope::text = 'Quran'::text AND rule_id::text ~ '^R-QUR-[0-9]{3,}$'::text", name: "rules_id_matches_corpus_check"
    t.check_constraint "corpus_scope::text = ANY (ARRAY['Hebrew OT'::character varying::text, 'Greek OT/LXX'::character varying::text, 'Greek NT'::character varying::text, 'Quran'::character varying::text])", name: "rules_corpus_scope_check"
    t.check_constraint "status::text = ANY (ARRAY['active'::character varying::text, 'retired'::character varying::text, 'draft'::character varying::text])", name: "rules_status_check"
    t.check_constraint "version >= 1", name: "rules_version_check"
  end

  create_table "shares", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.string "shareable_type", null: false
    t.bigint "shareable_id", null: false
    t.bigint "recipient_id"
    t.text "message"
    t.datetime "read_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["recipient_id", "created_at"], name: "index_shares_on_recipient_id_and_created_at"
    t.index ["recipient_id"], name: "index_shares_on_recipient_id"
    t.index ["shareable_type", "shareable_id"], name: "index_shares_on_shareable"
    t.index ["shareable_type", "shareable_id"], name: "index_shares_on_shareable_type_and_shareable_id"
    t.index ["user_id", "recipient_id", "shareable_type", "shareable_id"], name: "index_shares_on_user_recipient_and_shareable", unique: true, where: "(recipient_id IS NOT NULL)"
    t.index ["user_id", "shareable_type", "shareable_id"], name: "index_shares_on_user_and_shareable_reshared", unique: true, where: "(recipient_id IS NULL)"
    t.index ["user_id"], name: "index_shares_on_user_id"
  end

  create_table "sources", force: :cascade do |t|
    t.text "code", null: false
    t.text "name", null: false
    t.text "description"
    t.bigint "language_id", null: false
    t.jsonb "rights_json"
    t.text "provenance"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "text_unit_type_id"
    t.index ["code"], name: "index_sources_on_code", unique: true
    t.index ["language_id"], name: "index_sources_on_language_id"
    t.index ["text_unit_type_id"], name: "index_sources_on_text_unit_type_id"
  end

  create_table "text_content_api_logs", force: :cascade do |t|
    t.uuid "text_content_id"
    t.string "source_name", null: false
    t.string "book_code", null: false
    t.integer "chapter"
    t.integer "verse"
    t.string "action", null: false
    t.text "request_payload"
    t.text "response_payload"
    t.string "status", null: false
    t.text "error_message"
    t.string "ai_model_name"
    t.datetime "created_at", null: false
    t.index ["created_at"], name: "index_text_content_api_logs_on_created_at"
    t.index ["source_name", "book_code", "chapter", "verse"], name: "idx_tc_api_logs_location"
    t.index ["text_content_id"], name: "index_text_content_api_logs_on_text_content_id"
  end

  create_table "text_content_revisions", force: :cascade do |t|
    t.uuid "text_content_id", null: false
    t.text "previous_value", null: false
    t.datetime "replaced_at", default: -> { "now()" }, null: false
    t.bigint "translation_run_id", null: false
    t.index ["text_content_id"], name: "index_text_content_revisions_on_text_content_id"
    t.index ["translation_run_id"], name: "index_text_content_revisions_on_translation_run_id"
    t.check_constraint "btrim(previous_value) <> ''::text", name: "text_content_revisions_previous_value_check"
  end

  create_table "text_content_tokens", force: :cascade do |t|
    t.uuid "text_content_id", null: false
    t.integer "position", null: false
    t.string "ref", limit: 16, null: false
    t.text "surface", null: false
    t.text "word", null: false
    t.text "normalized"
    t.text "lemma", null: false
    t.string "pos", limit: 8
    t.string "parsing", limit: 32, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "kind", limit: 16, default: "word", null: false
    t.string "source_word_id", limit: 16
    t.string "source_n", limit: 16
    t.text "source_xml"
    t.index ["lemma"], name: "index_text_content_tokens_on_lemma"
    t.index ["text_content_id", "position"], name: "index_text_content_tokens_on_text_content_id_and_position", unique: true
  end

  create_table "text_contents", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.bigint "source_id", null: false
    t.bigint "book_id", null: false
    t.bigint "text_unit_type_id", null: false
    t.bigint "language_id", null: false
    t.uuid "parent_unit_id"
    t.integer "unit_group"
    t.string "unit"
    t.text "content", null: false
    t.string "unit_key", limit: 255, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.jsonb "word_for_word_translation", default: []
    t.text "lsv_literal_reconstruction"
    t.datetime "content_populated_at"
    t.text "content_populated_by"
    t.datetime "content_validated_at"
    t.text "content_validated_by"
    t.jsonb "content_validation_result"
    t.text "validation_notes"
    t.string "addressed_party_code", limit: 50
    t.text "addressed_party_custom_name"
    t.string "responsible_party_code", limit: 50
    t.text "responsible_party_custom_name"
    t.string "genre_code", limit: 50
    t.string "population_status", default: "pending"
    t.text "population_error_message"
    t.datetime "last_population_attempt_at"
    t.text "source_xml"
    t.index ["book_id", "population_status"], name: "index_text_contents_on_book_id_and_population_status"
    t.index ["book_id"], name: "index_text_contents_on_book_id"
    t.index ["language_id"], name: "index_text_contents_on_language_id"
    t.index ["parent_unit_id"], name: "index_text_contents_on_parent_unit_id"
    t.index ["population_status"], name: "index_text_contents_on_population_status"
    t.index ["source_id", "book_id", "unit_key"], name: "index_text_contents_on_source_book_unit_key", unique: true
    t.index ["source_id", "book_id"], name: "index_text_contents_on_source_id_and_book_id"
    t.index ["source_id", "population_status"], name: "index_text_contents_on_source_id_and_population_status"
    t.index ["source_id"], name: "index_text_contents_on_source_id"
    t.index ["text_unit_type_id"], name: "index_text_contents_on_text_unit_type_id"
    t.index ["unit_group", "unit"], name: "index_text_contents_on_unit_group_and_unit"
  end

  create_table "text_translations", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.uuid "text_content_id", null: false
    t.bigint "language_target_id", null: false
    t.text "ai_translation", null: false
    t.text "ai_explanation", null: false
    t.string "ai_model_name", limit: 100
    t.decimal "ai_confidence_score", precision: 4, scale: 3
    t.integer "revision_number", default: 1, null: false
    t.boolean "is_latest", default: true, null: false
    t.datetime "confirmed_at"
    t.string "confirmed_by", limit: 100
    t.text "notes"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.text "summary_and_differences"
    t.index ["language_target_id"], name: "index_text_translations_on_language_target_id"
    t.index ["text_content_id", "is_latest"], name: "index_text_translations_on_content_latest"
    t.index ["text_content_id", "revision_number"], name: "index_text_translations_on_content_and_revision", unique: true
  end

  create_table "text_unit_types", force: :cascade do |t|
    t.text "code", null: false
    t.text "name", null: false
    t.text "description"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["code"], name: "index_text_unit_types_on_code", unique: true
  end

  create_table "theories", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.string "title", null: false
    t.text "description"
    t.string "status", default: "in_review", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["user_id"], name: "index_theories_on_user_id"
  end

  create_table "translation_runs", force: :cascade do |t|
    t.string "translation_run_id", limit: 20, null: false
    t.string "status", default: "queued", null: false
    t.text "notes"
    t.bigint "created_by_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "run_type", default: "original", null: false
    t.bigint "parent_run_id"
    t.string "corpus", null: false
    t.uuid "text_content_id", null: false
    t.bigint "source_id", null: false
    t.integer "current_round", default: 1, null: false
    t.string "assigned_bots", default: [], null: false, array: true
    t.jsonb "token_counts", default: {}, null: false
    t.datetime "started_at"
    t.datetime "completed_at"
    t.index ["created_by_id"], name: "index_translation_runs_on_created_by_id"
    t.index ["parent_run_id"], name: "index_translation_runs_on_parent_run_id"
    t.index ["source_id"], name: "index_translation_runs_on_source_id"
    t.index ["status"], name: "index_translation_runs_on_status"
    t.index ["text_content_id"], name: "index_translation_runs_on_text_content_id"
    t.index ["translation_run_id"], name: "index_translation_runs_on_translation_run_id", unique: true
    t.check_constraint "(run_type::text = 'challenge'::text) = (parent_run_id IS NOT NULL)", name: "translation_runs_parent_matches_type_check"
    t.check_constraint "assigned_bots <@ ARRAY['Lexicon'::character varying, 'Book Owner'::character varying, 'Translator'::character varying, 'Rules Checker'::character varying, 'Judge'::character varying, 'Manager'::character varying]", name: "translation_runs_assigned_bots_check"
    t.check_constraint "corpus::text = ANY (ARRAY['Hebrew OT'::character varying::text, 'Greek OT/LXX'::character varying::text, 'Greek NT'::character varying::text, 'Quran'::character varying::text])", name: "translation_runs_corpus_check"
    t.check_constraint "current_round >= 1 AND current_round <= 2", name: "translation_runs_current_round_check"
    t.check_constraint "jsonb_typeof(token_counts) = 'object'::text", name: "translation_runs_token_counts_check"
    t.check_constraint "parent_run_id IS NULL OR parent_run_id <> id", name: "translation_runs_not_own_parent_check"
    t.check_constraint "run_type::text = ANY (ARRAY['original'::character varying::text, 'challenge'::character varying::text])", name: "translation_runs_run_type_check"
    t.check_constraint "status::text = ANY (ARRAY['queued'::character varying::text, 'in_progress'::character varying::text, 'rules_review'::character varying::text, 'judge_review'::character varying::text, 'escalated'::character varying::text, 'approved'::character varying::text, 'rejected'::character varying::text])", name: "translation_runs_status_check"
    t.check_constraint "translation_run_id::text ~ '^TR-[0-9]{3,}$'::text", name: "translation_runs_id_format_check"
  end

  create_table "users", force: :cascade do |t|
    t.string "email", default: "", null: false
    t.string "encrypted_password", default: "", null: false
    t.string "reset_password_token"
    t.datetime "reset_password_sent_at"
    t.datetime "remember_created_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "confirmation_token"
    t.datetime "confirmed_at"
    t.datetime "confirmation_sent_at"
    t.string "unconfirmed_email"
    t.string "provider"
    t.string "uid"
    t.string "full_name"
    t.string "avatar_url"
    t.integer "role"
    t.text "about"
    t.string "phone"
    t.integer "naming_preference"
    t.text "oauth_token"
    t.text "oauth_token_secret"
    t.text "oauth_refresh_token"
    t.datetime "oauth_expires_at"
    t.decimal "latitude", precision: 10, scale: 6
    t.decimal "longitude", precision: 10, scale: 6
    t.string "city"
    t.string "country"
    t.datetime "terms_agreed_at"
    t.boolean "location_consent", default: false
    t.text "veritalk_profile_memory"
    t.string "religious_tradition"
    t.string "tradition_canon"
    t.text "favorite_teachers"
    t.integer "preset_avatar_id"
    t.index ["confirmation_token"], name: "index_users_on_confirmation_token", unique: true
    t.index ["email"], name: "index_users_on_email", unique: true
    t.index ["latitude", "longitude"], name: "index_users_on_latitude_and_longitude"
    t.index ["reset_password_token"], name: "index_users_on_reset_password_token", unique: true
    t.index ["terms_agreed_at"], name: "index_users_on_terms_agreed_at"
  end

  create_table "veritalk_token_usages", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.bigint "conversation_id", null: false
    t.integer "input_tokens"
    t.integer "output_tokens"
    t.integer "total_tokens"
    t.datetime "used_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["conversation_id"], name: "index_veritalk_token_usages_on_conversation_id"
    t.index ["user_id"], name: "index_veritalk_token_usages_on_user_id"
  end

  create_table "veritalk_validators", force: :cascade do |t|
    t.string "name", null: false
    t.text "description"
    t.text "system_prompt", null: false
    t.boolean "is_active", default: false, null: false
    t.integer "version", default: 1, null: false
    t.string "created_by_type"
    t.bigint "created_by_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "purpose", default: "forensic", null: false
    t.index ["created_by_type", "created_by_id"], name: "index_veritalk_validators_on_created_by"
    t.index ["is_active"], name: "index_veritalk_validators_on_is_active"
    t.index ["name"], name: "index_veritalk_validators_on_name"
    t.index ["purpose"], name: "index_veritalk_validators_on_purpose"
  end

  create_table "workflow_rules", force: :cascade do |t|
    t.string "rule_id", limit: 20, null: false
    t.text "rule_text", null: false
    t.string "category", null: false
    t.string "applies_to", limit: 100, null: false
    t.string "corpus_scope", null: false
    t.integer "version", default: 1, null: false
    t.boolean "active", default: false, null: false
    t.date "effective_date", null: false
    t.string "status", default: "draft", null: false
    t.bigint "updated_by_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["active", "category", "corpus_scope"], name: "index_workflow_rules_on_active_and_category_and_corpus_scope"
    t.index ["applies_to"], name: "index_workflow_rules_active_applies_to", where: "active"
    t.index ["rule_id", "version"], name: "index_workflow_rules_on_rule_id_and_version", unique: true
    t.index ["rule_id"], name: "index_workflow_rules_one_active_per_rule_id", unique: true, where: "active"
    t.index ["updated_by_id"], name: "index_workflow_rules_on_updated_by_id"
    t.check_constraint "active = (status::text = 'active'::text)", name: "workflow_rules_active_matches_status_check"
    t.check_constraint "btrim(applies_to::text) <> ''::text", name: "workflow_rules_applies_to_check"
    t.check_constraint "category::text = ANY (ARRAY['routing'::character varying::text, 'communication_limit'::character varying::text, 'judge_behavior'::character varying::text, 'escalation'::character varying::text, 'manager_behavior'::character varying::text])", name: "workflow_rules_category_check"
    t.check_constraint "corpus_scope::text = ANY (ARRAY['Hebrew OT'::character varying::text, 'Greek OT/LXX'::character varying::text, 'Greek NT'::character varying::text, 'Quran'::character varying::text, 'all'::character varying::text])", name: "workflow_rules_corpus_scope_check"
    t.check_constraint "rule_id::text ~ '^WR-[0-9]{3,}$'::text", name: "workflow_rules_id_format_check"
    t.check_constraint "status::text = ANY (ARRAY['active'::character varying::text, 'retired'::character varying::text, 'draft'::character varying::text])", name: "workflow_rules_status_check"
    t.check_constraint "version >= 1", name: "workflow_rules_version_check"
  end

  add_foreign_key "active_storage_attachments", "active_storage_blobs", column: "blob_id"
  add_foreign_key "active_storage_variant_records", "active_storage_blobs", column: "blob_id"
  add_foreign_key "ai_evidence_usages", "users"
  add_foreign_key "alchemy_elements", "alchemy_page_versions", column: "page_version_id", on_delete: :cascade
  add_foreign_key "alchemy_ingredients", "alchemy_elements", column: "element_id", on_delete: :cascade
  add_foreign_key "alchemy_languages", "alchemy_sites", column: "site_id"
  add_foreign_key "alchemy_nodes", "alchemy_languages", column: "language_id"
  add_foreign_key "alchemy_nodes", "alchemy_pages", column: "page_id", on_delete: :restrict
  add_foreign_key "alchemy_page_mutexes", "alchemy_pages", column: "page_id"
  add_foreign_key "alchemy_page_versions", "alchemy_pages", column: "page_id", on_delete: :cascade
  add_foreign_key "alchemy_pages", "alchemy_languages", column: "language_id"
  add_foreign_key "alchemy_picture_descriptions", "alchemy_languages", column: "language_id"
  add_foreign_key "alchemy_picture_descriptions", "alchemy_pictures", column: "picture_id"
  add_foreign_key "alchemy_picture_thumbs", "alchemy_pictures", column: "picture_id"
  add_foreign_key "book_briefs", "books"
  add_foreign_key "book_briefs", "users", column: "updated_by_id", on_delete: :nullify
  add_foreign_key "canon_books", "books"
  add_foreign_key "canon_books", "canons"
  add_foreign_key "canon_text_contents", "canons"
  add_foreign_key "canon_text_contents", "text_contents"
  add_foreign_key "challenges", "claims"
  add_foreign_key "challenges", "evidences"
  add_foreign_key "challenges", "users"
  add_foreign_key "chargebee_billings", "chargebee_subscriptions"
  add_foreign_key "chargebee_billings", "users"
  add_foreign_key "chargebee_subscriptions", "chargebee_plans"
  add_foreign_key "chargebee_subscriptions", "users"
  add_foreign_key "claims", "users"
  add_foreign_key "comments", "users"
  add_foreign_key "conversation_messages", "conversations"
  add_foreign_key "conversation_summaries", "conversations"
  add_foreign_key "conversations", "users"
  add_foreign_key "corpus_sources", "sources"
  add_foreign_key "corpus_sources", "users", column: "updated_by_id", on_delete: :nullify
  add_foreign_key "decision_trails", "translation_runs", on_delete: :restrict
  add_foreign_key "evidences", "claims"
  add_foreign_key "follows", "users"
  add_foreign_key "follows", "users", column: "followed_user"
  add_foreign_key "grok_bot_connections", "bot_groups", on_delete: :restrict
  add_foreign_key "grok_bot_connections", "users", column: "created_by_id", on_delete: :nullify
  add_foreign_key "grok_bot_tool_calls", "grok_bot_connections", on_delete: :cascade
  add_foreign_key "group_memberships", "groups"
  add_foreign_key "group_memberships", "users"
  add_foreign_key "groups", "users", column: "leader_id"
  add_foreign_key "languages", "directions"
  add_foreign_key "likes", "users"
  add_foreign_key "notifications", "users"
  add_foreign_key "notifications", "users", column: "actor_id"
  add_foreign_key "peers", "users"
  add_foreign_key "peers", "users", column: "peer_id"
  add_foreign_key "rules", "users", column: "updated_by_id", on_delete: :nullify
  add_foreign_key "shares", "users"
  add_foreign_key "shares", "users", column: "recipient_id"
  add_foreign_key "sources", "languages"
  add_foreign_key "sources", "text_unit_types"
  add_foreign_key "text_content_revisions", "text_contents", on_delete: :restrict
  add_foreign_key "text_content_revisions", "translation_runs", on_delete: :restrict
  add_foreign_key "text_content_tokens", "text_contents", on_delete: :cascade
  add_foreign_key "text_contents", "books"
  add_foreign_key "text_contents", "genre_types", column: "genre_code", primary_key: "code"
  add_foreign_key "text_contents", "languages"
  add_foreign_key "text_contents", "party_types", column: "addressed_party_code", primary_key: "code"
  add_foreign_key "text_contents", "party_types", column: "responsible_party_code", primary_key: "code"
  add_foreign_key "text_contents", "sources"
  add_foreign_key "text_contents", "text_unit_types"
  add_foreign_key "text_translations", "languages", column: "language_target_id"
  add_foreign_key "text_translations", "text_contents"
  add_foreign_key "theories", "users"
  add_foreign_key "translation_runs", "sources", on_delete: :restrict
  add_foreign_key "translation_runs", "text_contents", on_delete: :restrict
  add_foreign_key "translation_runs", "translation_runs", column: "parent_run_id", on_delete: :restrict
  add_foreign_key "translation_runs", "users", column: "created_by_id", on_delete: :nullify
  add_foreign_key "veritalk_token_usages", "conversations"
  add_foreign_key "veritalk_token_usages", "users"
  add_foreign_key "workflow_rules", "users", column: "updated_by_id", on_delete: :nullify
end
