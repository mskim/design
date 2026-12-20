require "test_helper"

# One test per page that gets the studio sidebar (spec: every page inside a theme).
class Design::SidebarPagesTest < ActionDispatch::IntegrationTest
  setup do
    sign_in :david
    @theme = Design::Theme.create!(name: "Rail #{SecureRandom.hex(3)}", locale: "ko", user_id: users(:david).id)
    @ps    = @theme.paper_sizes.create!(size_name: "신국판", width_mm: 152, height_mm: 225)
    @dd    = @ps.document_designs.create!(doc_type: "chapter")
  end

  test "theme overview renders the sidebar and no pill bar" do
    get design.theme_path(@theme, paper_size_id: @ps.id)
    assert_response :success
    assert_select "aside select[data-sidebar='size'] option[selected][value='152x225']"
    assert_select "aside a[href=?]", design.edit_theme_paper_size_document_design_path(@theme, @ps, @dd)
    # `aside + main` is the shell's content region; the design layout wraps the whole
    # studio in an outer <main>, so a bare `main` selector would also reach the rail.
    assert_select "aside + main a.rounded-full", false, "pill bar should be gone"
    assert_select "aside + main a[href=?]", design.new_theme_paper_size_path(@theme), false
  end

  A4 = "210x297"

  def size_option(key) = css_select("aside select[data-sidebar='size'] option[value='#{key}']").first

  test "theme overview size options point at the overview at each size" do
    get design.theme_path(@theme, paper_size_id: @ps.id)
    assert_equal design.theme_path(@theme, size: A4), size_option(A4)["data-url"]
    assert_equal design.theme_path(@theme), size_option("152x225")["data-url"]
  end

  test "the default size's key is the default size; a size the theme doesn't offer is a 404" do
    get design.theme_path(@theme, size: "152x225")
    assert_response :success
    assert_select "aside select[data-sidebar='size'] option[selected][value='152x225']"
    [ "297x210", "999x999", "A4" ].each do |size|
      get design.theme_path(@theme, size: size)
      assert_response :not_found, size
    end
  end

  test "design editor highlights its design and switches size to the same doc type there" do
    get design.edit_theme_paper_size_document_design_path(@theme, @ps, @dd)
    assert_response :success
    assert_select "aside a[aria-current='page'][href=?]", design.edit_theme_paper_size_document_design_path(@theme, @ps, @dd)
    assert_equal design.edit_theme_paper_size_document_design_path(@theme, @ps, @dd, size: A4), size_option(A4)["data-url"]
  end

  test "paragraph style edit page switches size to the same style there" do
    style = @dd.paragraph_styles.create!(name: "body")
    get design.theme_paper_size_document_design_style_path(@theme, @ps, @dd, style.name)
    assert_equal design.theme_paper_size_document_design_style_path(@theme, @ps, @dd, style.name, size: A4), size_option(A4)["data-url"]
  end

  test "table style editor highlights the table style; size options go to the overview at that size" do
    ts = @theme.table_styles.find_by!(name: "grid")
    get design.edit_theme_table_style_path(@theme, ts)
    assert_response :success
    assert_select "aside a[aria-current='page'][href=?]", design.edit_theme_table_style_path(@theme, ts)
    assert_equal design.theme_path(@theme, size: A4), size_option(A4)["data-url"]
  end

  test "paper size edit highlights size settings; size options go to the overview at that size" do
    get design.edit_theme_paper_size_path(@theme, @ps)
    assert_response :success
    assert_select "aside a[aria-current='page'][href=?]", design.edit_theme_paper_size_path(@theme, @ps)
    assert_equal design.theme_path(@theme, size: A4), size_option(A4)["data-url"]
  end

  test "base paragraph style form highlights size settings; size options go to the overview at that size" do
    style = @ps.paragraph_styles.create!(name: "h2")
    get design.edit_theme_paper_size_base_paragraph_style_path(@theme, @ps, style)
    assert_response :success
    assert_select "aside a[aria-current='page'][href=?]", design.edit_theme_paper_size_path(@theme, @ps)
    assert_equal design.theme_path(@theme, size: A4), size_option(A4)["data-url"]
  end

  test "paragraph style edit page highlights the parent design" do
    style = @dd.paragraph_styles.create!(name: "body")
    get design.theme_paper_size_document_design_style_path(@theme, @ps, @dd, style.name)
    assert_response :success
    assert_select "aside a[aria-current='page'][href=?]", design.edit_theme_paper_size_document_design_path(@theme, @ps, @dd)
  end

  test "theme-level paragraph style form renders the rail with nothing highlighted" do
    style = @theme.base_paragraph_styles.create!(name: "body")
    get design.edit_theme_theme_paragraph_style_path(@theme, style)
    assert_response :success
    assert_select "aside select[data-sidebar='size']"
    assert_select "aside [aria-current='page']", false
    assert_select "header", 1
  end

  test "document-level paragraph style edit page highlights the design" do
    style = @dd.paragraph_styles.create!(name: "caption")
    get design.theme_paper_size_document_design_style_path(@theme, @ps, @dd, style.name)
    assert_response :success
    assert_select "aside a[aria-current='page'][href=?]", design.edit_theme_paper_size_document_design_path(@theme, @ps, @dd)
  end
end
