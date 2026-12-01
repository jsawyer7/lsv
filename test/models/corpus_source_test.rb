require 'test_helper'

class CorpusSourceTest < ActiveSupport::TestCase
  self.fixture_table_names = []

  setup do
    heb = Language.unscoped.create!(code: 'hbo', name: 'Hebrew')
    grc = Language.unscoped.create!(code: 'grc', name: 'Greek')
    @wlc = Source.unscoped.create!(code: 'MT_WLC', name: 'WLC', language: heb)
    @wlc2 = Source.unscoped.create!(code: 'MT_OTHER', name: 'Other Hebrew', language: heb)
    @sbl = Source.unscoped.create!(code: 'GRK_SBLGNT', name: 'SBLGNT', language: grc)
  end

  def bind(**attrs)
    CorpusSource.publish_new!({ corpus: 'Hebrew OT', source: @wlc, effective_date: Date.current, status: 'active' }.merge(attrs))
  end

  test 'schema matches the spec: columns, unique id+version, active+corpus index' do
    cols = CorpusSource.columns_hash
    assert_equal %w[active corpus corpus_sources_id created_at effective_date id source_id status updated_at updated_by_id version],
                 cols.keys.sort
    assert_equal :boolean, cols['active'].type
    assert_equal :integer, cols['version'].type
    assert_equal :date, cols['effective_date'].type
    cols.slice(*%w[corpus_sources_id corpus source_id active version effective_date status]).each_value { |c| refute c.null }

    indexes = CorpusSource.connection.indexes(:corpus_sources)
    assert indexes.any? { |i| i.columns == %w[corpus_sources_id version] && i.unique && i.where.nil? }, 'unique id+version'
    assert indexes.any? { |i| i.columns == %w[active corpus] && !i.unique }, 'index on active, corpus'
    assert CorpusSource.connection.foreign_keys(:corpus_sources).any? { |fk| fk.to_table == 'sources' && fk.column == 'source_id' }
  end

  test 'ids are stable, sequential and in CS-001 format; first version is 1' do
    a = bind
    b = bind(corpus: 'Greek NT', source: @sbl)
    assert_equal %w[CS-001 CS-002], [a.corpus_sources_id, b.corpus_sources_id]
    assert_equal [1, 1], [a.version, b.version]
    refute CorpusSource.new(corpus_sources_id: 'CS1', corpus: 'Quran', source: @sbl, effective_date: Date.current, status: 'draft', version: 1).valid?
  end

  test 'update inserts the next version, previous row goes inactive, nothing deleted' do
    v1 = bind
    v2 = v1.publish_version!(effective_date: Date.current + 1, status: 'active', source_id: @wlc2.id)

    assert_equal [1, 2], CorpusSource.where(corpus_sources_id: 'CS-001').order(:version).pluck(:version)
    assert v2.active?
    assert_equal 'CS-001', v2.corpus_sources_id
    assert_equal @wlc2.id, v2.source_id
    refute v1.reload.active?
    assert_equal @wlc.id, v1.source_id
    assert_equal 1, CorpusSource.where(corpus_sources_id: 'CS-001', active: true).count
    assert_equal 2, CorpusSource.count
  end

  test 'bots query WHERE active = true AND corpus = ?' do
    bind
    bind(source: @wlc2)
    bind(corpus: 'Greek NT', source: @sbl)
    bind(corpus: 'Quran', source: @sbl, status: 'draft')
    retired = bind(corpus: 'Greek OT/LXX', source: @sbl)
    retired.retire!

    assert_equal %w[MT_OTHER MT_WLC], CorpusSource.active_for_corpus('Hebrew OT').map { |c| c.source.code }.sort
    assert_equal %w[GRK_SBLGNT], CorpusSource.active_for_corpus('Greek NT').map { |c| c.source.code }
    assert_empty CorpusSource.active_for_corpus('Quran')
    assert_empty CorpusSource.active_for_corpus('Greek OT/LXX')
    assert_match(/WHERE .*"active" = TRUE.*"corpus" = 'Hebrew OT'/m, CorpusSource.active_for_corpus('Hebrew OT').to_sql)
  end

  test 'draft versions are not active and do not replace the active one' do
    v1 = bind
    draft = v1.publish_version!(effective_date: Date.current, status: 'draft')
    refute draft.active?
    assert v1.reload.active?
  end

  test 'published rows cannot be edited in place or deleted' do
    row = bind
    %i[corpus source_id effective_date version corpus_sources_id].each do |attr|
      value = { corpus: 'Quran', source_id: @wlc2.id, effective_date: Date.current + 9, version: 7, corpus_sources_id: 'CS-099' }[attr]
      refute row.reload.update(attr => value), "#{attr} must be immutable"
    end
    refute row.destroy
    assert CorpusSource.exists?(row.id)
    assert_raises(ActiveRecord::RecordNotDestroyed) { row.destroy! }
  end

  test 'the corpus of a binding can never change across versions' do
    row = bind
    bad = CorpusSource.new(corpus_sources_id: row.corpus_sources_id, corpus: 'Quran', source: @sbl,
                           effective_date: Date.current, status: 'draft', version: 2)
    refute bad.valid?
    assert_match(/does not match/, bad.errors.full_messages.to_sentence)
  end

  test 'an edition is bound to a corpus once; the same edition may serve a different corpus id only once active' do
    bind
    dup = CorpusSource.new(corpus: 'Hebrew OT', source: @wlc, effective_date: Date.current, status: 'active', version: 1, corpus_sources_id: 'CS-050')
    refute dup.valid?
    assert_match(/already binds/, dup.errors.full_messages.to_sentence)
    assert_raises(ActiveRecord::RecordNotUnique) { dup.save!(validate: false) }
  end

  test 'database constraints reject bad data even without validations' do
    row = bind
    attrs = row.attributes.except('id')
    assert_raises(ActiveRecord::StatementInvalid) { CorpusSource.new(attrs.merge('corpus_sources_id' => 'CS-010', 'corpus' => 'Bible')).save!(validate: false) }
    assert_raises(ActiveRecord::StatementInvalid) { CorpusSource.new(attrs.merge('corpus_sources_id' => 'CS-011', 'status' => 'bogus', 'active' => false)).save!(validate: false) }
    assert_raises(ActiveRecord::StatementInvalid) { CorpusSource.new(attrs.merge('corpus_sources_id' => 'CS-012', 'source_id' => @wlc2.id, 'active' => false, 'status' => 'active')).save!(validate: false) }
    assert_raises(ActiveRecord::StatementInvalid) { CorpusSource.new(attrs.merge('corpus_sources_id' => 'CS-013', 'version' => 0, 'active' => false, 'status' => 'draft')).save!(validate: false) }
  end

  test 'a source that is bound cannot be deleted' do
    bind
    refute @wlc.destroy
    assert Source.unscoped.exists?(@wlc.id)
  end
end
