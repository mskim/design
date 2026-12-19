namespace :design do
  desc "Compact doc-type paragraph styles to only the fields that differ from their parent, for every draft theme"
  task normalize_paragraph_styles: :environment do
    # Drafts only: a published design never changes (spec 2026-12-19 D2).
    Design::Theme.starter_themes.where(state: "draft").find_each do |theme|
      Design::ParagraphStyleNormalizer.call(theme)
      puts "normalised #{theme.name}"
    end
  end
end

namespace :design do
  desc "Give every draft starter theme one paper size, its first (dry run unless APPLY=1; SPLIT=1 makes each other size its own design first)"
  task single_size: :environment do
    apply = ENV["APPLY"] == "1"
    split = ENV["SPLIT"] == "1"
    # Book designs are copied with one size already. Drafts only: a published design never
    # changes (spec 2026-12-19 D2).
    plans = Design::Theme.starter_themes.where(state: "draft").order(:id).filter_map { |theme| Design::SingleSize.plan(theme, split: split) }
    plans.each do |plan|
      Design::SingleSize.collapse!(plan.theme, split: split) if apply
      puts "#{apply ? "collapsed" : "would collapse"} #{plan}"
    end
    puts "#{plans.size} theme(s) with more than one paper size."
    puts "Dry run: nothing changed. Run with APPLY=1 to apply (SPLIT=1 to keep each other size as its own design)." unless apply
  end
end

namespace :design do
  desc "Import a curated theme file (book_write themes/<name>.db) over a draft theme, keeping its id; writes " \
       "tmp/conversion/<theme>.md (FORCE=1: over a theme of another name)"
  task :import_curated, [ :path, :theme_id ] => :environment do |_, args|
    path, id = args.values_at(:path, :theme_id)
    abort "usage: bin/rails 'design:import_curated[path/to/<name>.db,THEME_ID]' [FORCE=1]" if path.blank? || id.blank?
    abort "#{path}: no such file" unless File.file?(path)
    abort "design:import_curated: book_design only (Design.authoring?)" unless Design.authoring?
    theme = Design::Theme.find_by(id: id) or abort "no theme #{id}"
    importer = Design::CuratedThemeImport.new(path, theme: theme)
    problem = importer.mismatch(force: ENV["FORCE"] == "1") and abort problem

    report = importer.import!
    out = Rails.root.join("tmp/conversion/#{theme.file_basename}.md")
    FileUtils.mkdir_p(out.dirname)
    File.write(out, report.to_markdown(theme.name))
    replaced = report.replaced ? "#{report.replaced.size} report lines against the replaced rows" : "no #{Design::CuratedThemeImport::SIZE} rows to compare"
    rules = report.rules_failure ? "size rules failed: #{report.rules_failure}" : "#{report.rules.sum { _2.size }} rule changes at #{report.rules.size} sizes"
    puts "#{theme.name}: #{replaced}; #{rules} → #{out}"
  rescue Design::BookDesignFile::Error, ArgumentError => e
    abort e.message
  end
end
