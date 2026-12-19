namespace :design do
  desc "Compact doc-type paragraph styles to only the fields that differ from their parent, for every theme"
  task normalize_paragraph_styles: :environment do
    Design::Theme.starter_themes.find_each do |theme|
      Design::ParagraphStyleNormalizer.call(theme)
      puts "normalised #{theme.name}"
    end
  end
end

namespace :design do
  desc "Give every starter theme one paper size, its first (dry run unless APPLY=1; SPLIT=1 makes each other size its own design first)"
  task single_size: :environment do
    apply = ENV["APPLY"] == "1"
    split = ENV["SPLIT"] == "1"
    # Book designs are copied with one size already.
    plans = Design::Theme.starter_themes.order(:id).filter_map { |theme| Design::SingleSize.plan(theme, split: split) }
    plans.each do |plan|
      Design::SingleSize.collapse!(plan.theme, split: split) if apply
      puts "#{apply ? "collapsed" : "would collapse"} #{plan}"
    end
    puts "#{plans.size} theme(s) with more than one paper size."
    puts "Dry run: nothing changed. Run with APPLY=1 to apply (SPLIT=1 to keep each other size as its own design)." unless apply
  end
end

namespace :design do
  desc "Import a curated theme file (book_write themes/<name>.db) over a theme, keeping its id; writes tmp/conversion/<theme>.md"
  task :import_curated, [ :path, :theme_id ] => :environment do |_, args|
    theme = Design::Theme.find(args.fetch(:theme_id))
    report = Design::CuratedThemeImport.new(args.fetch(:path), theme: theme).import!
    out = Rails.root.join("tmp/conversion/#{theme.file_basename}.md")
    FileUtils.mkdir_p(out.dirname)
    File.write(out, report.to_markdown(theme.name))
    puts "#{theme.name}: #{report.replaced.size} differences against the replaced rows; #{report.rules.sum { _2.size }} rule changes at #{report.rules.size} sizes → #{out}"
  end
end
