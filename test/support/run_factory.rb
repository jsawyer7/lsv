# Builds the rows a Translation Run needs (language, source, book, verse, an active Corpus Sources
# binding) so tests can say make_run(status: 'in_progress').
module RunFactory
  def run_world
    @run_world ||= begin
      lang = Language.unscoped.find_or_create_by!(code: 'hbo') { |l| l.name = 'Hebrew' }
      source = Source.unscoped.find_or_create_by!(code: 'MT_WLC') { |s| s.name = 'WLC'; s.language = lang }
      book = Book.unscoped.find_or_create_by!(code: 'GEN') { |b| b.std_name = 'Genesis' }
      unit_type = TextUnitType.unscoped.find_or_create_by!(code: 'BIB_VERSE') { |t| t.name = 'Verse' }
      if CorpusSource.active_for_corpus('Hebrew OT').where(source_id: source.id).none?
        CorpusSource.publish_new!(corpus: 'Hebrew OT', source: source, effective_date: Date.current, status: 'active')
      end
      { language: lang, source: source, book: book, unit_type: unit_type }
    end
  end

  # A verse (Text Contents row) in the world's source. Each call with a new `verse` makes a new row.
  def make_verse(verse: '1', chapter: 1, content: 'בראשית ברא', source: nil)
    w = run_world
    source ||= w[:source]
    TextContent.unscoped.find_or_create_by!(source_id: source.id, book_id: w[:book].id, unit_key: "#{source.code}|GEN|#{chapter}|#{verse}") do |t|
      t.text_unit_type = w[:unit_type]
      t.language = w[:language]
      t.unit_group = chapter
      t.unit = verse
      t.content = content
    end
  end

  def make_run(**attrs)
    verse = attrs.delete(:text_content) || make_verse
    TranslationRun.create!({ corpus: 'Hebrew OT', source: verse.source, text_content: verse }.merge(attrs))
  end
end
