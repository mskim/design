require "test_helper"

class Design::DocumentDesignsEditTest < ActionDispatch::IntegrationTest
  setup do
    sign_in :david
    @theme = Design::Theme.create!(name: "Owned #{SecureRandom.hex(3)}", locale: "ko", user_id: users(:david).id)
    @ps = @theme.paper_sizes.create!(size_name: "신국판", width_mm: 152, height_mm: 225)
    @dd = @ps.document_designs.create!(doc_type: "chapter")
  end

  test "edit renders the host's :document_design_edit buttons, given the design" do
    Design.config.actions.for(:document_design_edit) do |ctx|
      design = ctx[:document_design]
      [{ label: "Sample #{design.doc_type}", path: "/sample/#{design.id}", method: :get }]
    end

    get design.edit_theme_paper_size_document_design_path(@theme, @ps, @dd)

    assert_select "a[href=?]", "/sample/#{@dd.id}", text: "Sample chapter"
  ensure
    Design.config.actions.for(:document_design_edit) { [] }
  end

  # ── Tabbed PropertiesPanel is now the right pane ──

  test "edit renders the tabbed PropertiesPanel (ruby-ui--tabs data-controller present)" do
    get design.edit_theme_paper_size_document_design_path(@theme, @ps, @dd)
    assert_response :success
    assert_select "body.design-studio"
    assert_select "[data-controller~='ruby-ui--tabs']"
  end

  test "edit renders Layout, Typography, and Header/Footer tab triggers" do
    get design.edit_theme_paper_size_document_design_path(@theme, @ps, @dd)
    assert_response :success
    assert_includes response.body, "Layout"
    assert_includes response.body, "Typography"
    assert_includes response.body, "Header/Footer"
  end

  test "edit renders a submit button for a custom (editable) theme" do
    get design.edit_theme_paper_size_document_design_path(@theme, @ps, @dd)
    assert_response :success
    assert_select "button[type='submit']", text: "Save"
  end

  test "system theme edit returns forbidden (ensure_theme_editable guard)" do
    system_theme = Design::Theme.create!(name: "Classic #{SecureRandom.hex(3)}", locale: "ko", user_id: nil)
    sys_ps = system_theme.paper_sizes.create!(size_name: "신국판", width_mm: 152, height_mm: 225)
    sys_dd = sys_ps.document_designs.create!(doc_type: "chapter")
    get design.edit_theme_paper_size_document_design_path(system_theme, sys_ps, sys_dd)
    assert_response :forbidden
  end

  # The standalone document/base style lists below the tabs were removed; styles are
  # edited via the 단락정의 (typography) tab and by clicking styles in the preview.
  test "edit page no longer renders the standalone style lists" do
    @dd.paragraph_styles.create!(name: "caption")
    get design.edit_theme_paper_size_document_design_path(@theme, @ps, @dd)
    assert_response :success
    assert_select "h2", text: I18n.t("design.editor.document_styles"), count: 0
    assert_select "h2", text: I18n.t("design.editor.base_text_styles"), count: 0
  end

  # ── properties_panel endpoint ──

  test "properties_panel endpoint renders the PropertiesPanel frame with tabs" do
    get design.properties_panel_theme_paper_size_document_design_path(@theme, @ps, @dd)
    assert_response :success
    assert_select "turbo-frame#properties_panel"
    assert_select "[data-controller~='ruby-ui--tabs']"
  end

  test "properties_panel endpoint renders submit button for editable custom theme" do
    get design.properties_panel_theme_paper_size_document_design_path(@theme, @ps, @dd)
    assert_response :success
    assert_select "button[type='submit']", text: "Save"
  end

  test "properties_panel endpoint returns forbidden for system theme" do
    system_theme = Design::Theme.create!(name: "Classic #{SecureRandom.hex(3)}", locale: "ko", user_id: nil)
    sys_ps = system_theme.paper_sizes.create!(size_name: "신국판", width_mm: 152, height_mm: 225)
    sys_dd = sys_ps.document_designs.create!(doc_type: "chapter")
    get design.properties_panel_theme_paper_size_document_design_path(system_theme, sys_ps, sys_dd)
    assert_response :forbidden
  end

  # ── update ──

  test "update persists and redirects; the Page section's fields are no longer accepted here" do
    patch design.theme_paper_size_document_design_path(@theme, @ps, @dd),
          params: { document_design: { heading_height_in_lines: 4, column_count: 3, gutter: 20, body_line_count: 12 } }
    assert_response :redirect
    @dd.reload
    assert_equal 4, @dd.heading_height_in_lines
    assert_equal 1, @dd.column_count
    assert_equal 10, @dd.gutter.to_i
    assert_nil @dd[:body_line_count]
  end

  test "update persists the newly-ported text_box / page_bg / document_cover fields" do
    patch design.theme_paper_size_document_design_path(@theme, @ps, @dd), params: {
      document_design: {
        text_box_anchor_position: 5, text_box_grid_width: 4, text_box_grid_height: 6,
        page_bg_color: "CMYK=0,0,0,20", has_document_cover: "1", cover_type: "spread"
      }
    }
    assert_response :redirect
    @dd.reload
    assert_equal 5, @dd.text_box_anchor_position
    assert_equal 4, @dd.text_box_grid_width
    assert_equal 6, @dd.text_box_grid_height
    assert_equal "CMYK=0,0,0,20", @dd.page_bg_color
    assert @dd.has_document_cover?
    assert_equal "spread", @dd.cover_type
  end

  test "the photo fields are no longer accepted through the tabs form" do
    wing = @ps.document_designs.create!(doc_type: "front_wing")
    patch design.theme_paper_size_document_design_path(@theme, @ps, wing),
          params: { document_design: { photo_grid_width: 5, photo_anchor: 9, photo_fit: "contain" } }
    assert_response :redirect
    wing.reload
    assert_equal 3, wing.photo_grid_width
    assert_equal "cover", wing.photo_fit
  end

  test "update persists image_opacity, the logo box and the logo style for a front_page design" do
    front_page = @ps.document_designs.create!(doc_type: "front_page")
    patch design.theme_paper_size_document_design_path(@theme, @ps, front_page), params: {
      document_design: { image_opacity: 40, logo_width: 25, logo_height: 10 },
      logo_style: { text_align: "right", space_before: "4", space_after: "" }
    }
    assert_response :redirect
    front_page.reload
    assert_equal 40, front_page.image_opacity
    assert_in_delta 25.0, front_page.logo_width.to_f, 0.001
    assert_in_delta 10.0, front_page.logo_height.to_f, 0.001
    style = front_page.paragraph_styles.find_by!(name: "logo")
    assert_equal [ "right", 4.0, nil ], [ style.text_align, style.space_before&.to_f, style.space_after ]
    assert_equal "right", Design::LogoSpot.for(front_page).align
  end

  test "edit shows image_opacity for a cover panel; the logo section on the front page, the spine and the inside cover" do
    %w[front_page seneca inside_cover].each do |type|
      get design.edit_theme_paper_size_document_design_path(@theme, @ps, @ps.document_designs.create!(doc_type: type))
      assert_response :success
      assert_select "[name='document_design[logo_width]'][placeholder='20']", 1, type
      assert_select "[name='document_design[logo_height]'][placeholder='20']", 1, type
      # The spine's logo is always centred at its foot (designcraft_rb Cover#spine_logo): the box only.
      styled = type == "seneca" ? 0 : 1
      assert_select "select[name='logo_style[text_align]'] option[value='']", styled, type
      assert_select "[name='logo_style[space_before]']", styled, type
      assert_select "[name='logo_style[space_after]']", styled, type
      assert_select "[name='document_design[logo_position]'], [name='document_design[logo_offset]']", 0, type
    end

    back_page = @ps.document_designs.create!(doc_type: "back_page")
    get design.edit_theme_paper_size_document_design_path(@theme, @ps, back_page)
    assert_response :success
    assert_select "[name='document_design[image_opacity]']"
    assert_select "[name='document_design[logo_width]']", count: 0

    get design.edit_theme_paper_size_document_design_path(@theme, @ps, @dd)
    assert_response :success
    assert_select "[name='document_design[image_opacity]']", count: 0
    assert_select "[name='document_design[logo_width]']", count: 0
  end

  test "a blank logo alignment takes the publisher's again" do
    inside = @ps.document_designs.create!(doc_type: "inside_cover")
    inside.set_style_fields!("logo", "text_align" => "right", "space_before" => "3")
    patch design.theme_paper_size_document_design_path(@theme, @ps, inside),
          params: { document_design: { logo_width: 30 }, logo_style: { text_align: "" } }
    assert_response :redirect
    assert_nil inside.reload.paragraph_styles.find_by(name: "logo")&.text_align
    assert_equal "center", Design::LogoSpot.for(inside).align
  end

  test "a logo style sent for a page type without a logo spot is ignored" do
    patch design.theme_paper_size_document_design_path(@theme, @ps, @dd),
          params: { document_design: { heading_height_in_lines: 5 }, logo_style: { text_align: "right" } }
    assert_response :redirect
    assert_nil @dd.reload.paragraph_styles.find_by(name: "logo")
  end

  test "the spine's logo style params are ignored" do
    spine = @ps.document_designs.create!(doc_type: "seneca")
    patch design.theme_paper_size_document_design_path(@theme, @ps, spine),
          params: { document_design: { logo_width: 12 }, logo_style: { text_align: "right", space_before: "4" } }
    assert_response :redirect
    assert_in_delta 12.0, spine.reload.logo_width.to_f, 0.001
    assert_nil spine.paragraph_styles.find_by(name: "logo")
  end

  test "a logo_style param that is not a hash is no error: the layout is saved, the logo style untouched" do
    front_page = @ps.document_designs.create!(doc_type: "front_page")
    patch design.theme_paper_size_document_design_path(@theme, @ps, front_page),
          params: { document_design: { logo_width: 25 }, logo_style: "right" }
    assert_response :redirect
    assert_in_delta 25.0, front_page.reload.logo_width.to_f, 0.001
    assert_nil front_page.paragraph_styles.find_by(name: "logo")
  end

  test "a save with blank logo fields creates no logo row" do
    inside = @ps.document_designs.create!(doc_type: "inside_cover")
    patch design.theme_paper_size_document_design_path(@theme, @ps, inside),
          params: { document_design: { logo_width: 30 }, logo_style: { text_align: "", space_before: "", space_after: "" } }
    assert_response :redirect
    assert_nil inside.reload.paragraph_styles.find_by(name: "logo")
  end

  test "a save that blanks the only set logo field removes the row, and the written design has no logo" do
    inside = @ps.document_designs.create!(doc_type: "inside_cover")
    inside.set_style_fields!("logo", "text_align" => "right")
    patch design.theme_paper_size_document_design_path(@theme, @ps, inside),
          params: { document_design: { logo_width: 30 }, logo_style: { text_align: "", space_before: "", space_after: "" } }
    assert_response :redirect
    assert_nil inside.reload.paragraph_styles.find_by(name: "logo")
    refute_match(/^\s*logo:/, Design::BookDesignFile::DesignWriter.new(@theme.reload).to_yaml)
  end

  test "edit renders the editor toolbar with clickable theme and paper-size links" do
    get design.edit_theme_paper_size_document_design_path(@theme, @ps, @dd)
    assert_response :success
    assert_select "a[href=?]", design.theme_path(@theme)
    assert_select "a[href=?]", design.edit_theme_paper_size_path(@theme, @ps)
  end

  test "edit renders the doc-type dropdown wired to design--dropdown" do
    get design.edit_theme_paper_size_document_design_path(@theme, @ps, @dd)
    assert_select "[data-controller~='design--dropdown']"
    assert_select "[data-design--dropdown-target='menu']"
  end

  test "doc-type switcher lists interior siblings in reading order, excludes cover panels, marks current" do
    title    = @ps.document_designs.create!(doc_type: "title_page")
    epilogue = @ps.document_designs.create!(doc_type: "epilogue")
    cover    = @ps.document_designs.create!(doc_type: "front_page") # must be excluded
    get design.edit_theme_paper_size_document_design_path(@theme, @ps, @dd) # @dd = chapter
    # Scope to the switcher menu: the sidebar rail also links every design (cover
    # included) and its size select carries the chapter editor URL.
    menu_selector = "[data-design--dropdown-target='menu']"
    menu = css_select(menu_selector).first.to_html

    title_path    = design.edit_theme_paper_size_document_design_path(@theme, @ps, title)
    chapter_path  = design.edit_theme_paper_size_document_design_path(@theme, @ps, @dd)
    epilogue_path = design.edit_theme_paper_size_document_design_path(@theme, @ps, epilogue)
    cover_path    = design.edit_theme_paper_size_document_design_path(@theme, @ps, cover)

    # reading order: title_page (front) < chapter (body) < epilogue (rear)
    assert menu.index(title_path) < menu.index(chapter_path), "title_page before chapter"
    assert menu.index(chapter_path) < menu.index(epilogue_path), "chapter before epilogue"
    assert_select menu_selector do
      # cover panel excluded from the switcher
      assert_select "a[href=?]", cover_path, count: 0
      # current doc design highlighted
      assert_select "a.bg-blue-50[href=?]", chapter_path
    end
  end
end
