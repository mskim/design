require "test_helper"

class Design::PaperSizesTest < ActionDispatch::IntegrationTest
  setup do
    sign_in :david   # admin, can_design?
    @theme = Design::Theme.create!(name: "Owned #{SecureRandom.hex(3)}", locale: "ko", user_id: users(:david).id)
    @ps = @theme.paper_sizes.create!(size_name: "신국판", width_mm: 152, height_mm: 225)
  end

  test "new renders the page-size form with identity + dimension fields for a theme's first size" do
    @theme.paper_sizes.destroy_all
    get design.new_theme_paper_size_path(@theme)
    assert_response :success
    assert_select "body.design-studio"
    assert_select "input[name=?]", "paper_size[size_name]"
    assert_select "input[name=?]", "paper_size[width_mm]"
    assert_select "input[name=?]", "paper_size[height_mm]"
  end

  test "edit renders in the design layout with identity + margin fields + base styles entry" do
    get design.edit_theme_paper_size_path(@theme, @ps)
    assert_response :success
    assert_select "body.design-studio"
    assert_select "input[name=?]", "paper_size[size_name]"
    assert_select "input[name=?]", "paper_size[left_margin_mm]"
  end

  test "destroy refuses a theme's only size" do
    assert_no_difference -> { @theme.paper_sizes.count } do
      delete design.theme_paper_size_path(@theme, @ps)
    end
    assert_redirected_to design.edit_theme_paper_size_path(@theme, @ps)
    assert_equal I18n.t("design.paper_sizes.only_size"), flash[:alert]
  end

  test "update persists and redirects" do
    patch design.theme_paper_size_path(@theme, @ps), params: { paper_size: { left_margin_mm: 30 } }
    assert_response :redirect
    assert_equal 30.0, @ps.reload.left_margin_mm
  end

  test "update round-trips identity + margin fields" do
    patch design.theme_paper_size_path(@theme, @ps),
          params: { paper_size: { local_name: "신국판", width_mm: 150, top_margin_mm: 22 } }
    assert_response :redirect
    @ps.reload
    assert_equal "신국판", @ps.local_name
    assert_equal 150.0, @ps.width_mm
    assert_equal 22.0, @ps.top_margin_mm
  end

  test "update marks an edited generatable field as overridden" do
    patch design.theme_paper_size_path(@theme, @ps), params: { paper_size: { body_line_count: 99 } }
    assert @ps.reload.overridden?(:body_line_count), "edited generatable field must be marked overridden"
  end

  test "update with invalid params re-renders 422" do
    patch design.theme_paper_size_path(@theme, @ps), params: { paper_size: { size_name: "" } }
    assert_response :unprocessable_entity
  end

  test "create with valid params adds a theme's first size, auto-generates docs, and redirects" do
    @theme.paper_sizes.destroy_all
    assert_difference -> { @theme.paper_sizes.count }, 1 do
      post design.theme_paper_sizes_path(@theme),
           params: { paper_size: { size_name: "46판", width_mm: 127, height_mm: 188 } }
    end
    created = @theme.paper_sizes.order(:created_at).last
    assert_response :redirect
    assert_equal Design::DocumentDesign::ALL_DOC_TYPES.size, created.document_designs.count,
                 "create should seed every doc type via PaperSizeSeeder"
  end

  test "create with invalid params re-renders 422 with errors" do
    @theme.paper_sizes.destroy_all
    assert_no_difference -> { @theme.paper_sizes.count } do
      post design.theme_paper_sizes_path(@theme), params: { paper_size: { size_name: "", width_mm: 0 } }
    end
    assert_response :unprocessable_entity
    assert_select "div", text: /can.t be blank|greater than/i
  end

  test "destroy removes the size and cascades its document designs" do
    other = @theme.paper_sizes.create!(allow_another_size: true, size_name: "46판", width_mm: 127, height_mm: 188)
    Design::PaperSizeSeeder.call(other)   # model-built size has no docs; seed so we can assert the cascade
    dd_ids = other.document_designs.pluck(:id)
    assert dd_ids.any?
    assert_difference -> { @theme.paper_sizes.count }, -1 do
      delete design.theme_paper_size_path(@theme, other)
    end
    assert_response :redirect
    assert_equal 0, Design::DocumentDesign.where(id: dd_ids).count, "dependent: :destroy should cascade"
  end

  test "show links (in the sidebar rail) to edit the active paper size, and nowhere to copy it" do
    get design.theme_path(@theme, paper_size_id: @ps.id)
    assert_response :success
    assert_select "aside a[href=?]", design.edit_theme_paper_size_path(@theme, @ps)
    assert_select "a[href*='size_cop']", false
  end

  # A design has one paper size; its other sizes are derived (spec 2026-12-19 §6).
  test "a theme with a size refuses another: new and create go back to the theme with a flash" do
    get design.new_theme_paper_size_path(@theme)
    assert_redirected_to design.theme_path(@theme)
    assert_equal I18n.t("design.paper_sizes.one_size_only"), flash[:alert]

    assert_no_difference -> { @theme.paper_sizes.count } do
      post design.theme_paper_sizes_path(@theme), params: { paper_size: { size_name: "A4", width_mm: 210, height_mm: 297 } }
    end
    assert_redirected_to design.theme_path(@theme)
  end

  test "regenerate re-derives non-overridden defaults but preserves an overridden field" do
    # Override body_line_count via update; regenerate must keep it.
    patch design.theme_paper_size_path(@theme, @ps), params: { paper_size: { body_line_count: 99 } }
    # Clear a non-overridden margin to a sentinel so we can see it recomputed.
    @ps.update_columns(left_margin_mm: 1)
    post design.regenerate_theme_paper_size_path(@theme, @ps)
    assert_response :redirect
    @ps.reload
    assert_equal 99, @ps.body_line_count, "overridden field must survive regenerate"
    assert_not_equal 1.0, @ps.left_margin_mm, "non-overridden margin should be recomputed"
  end

  test "write actions are forbidden on a non-editable (system) theme" do
    system_theme = Design::Theme.create!(name: "Sys #{SecureRandom.hex(3)}", locale: "ko", user_id: nil)
    sys_ps = system_theme.paper_sizes.create!(size_name: "신국판", width_mm: 152, height_mm: 225)
    patch design.theme_paper_size_path(system_theme, sys_ps), params: { paper_size: { left_margin_mm: 5 } }
    assert_response :forbidden
    delete design.theme_paper_size_path(system_theme, sys_ps)
    assert_response :forbidden
  end

  test "a theme with no size renders its show page; the rail still offers a new-size link" do
    # The studio no longer deletes a theme's only size, but a theme can have
    # none (made from scratch): view_template falls to the empty-state branch
    # (no doc grid / Edit link), not a broken edit URL. The sidebar rail still
    # renders "＋ new size" so the designer can add its first.
    @ps.destroy
    assert_equal 0, @theme.reload.paper_sizes.count
    get design.theme_path(@theme)
    assert_response :success
    assert_select "aside a[href=?]", design.new_theme_paper_size_path(@theme), count: 1
  end

  test "edit from the design editor carries return_to; update returns to that editor" do
    dd = @ps.document_designs.create!(doc_type: "chapter")
    get design.edit_theme_paper_size_path(@theme, @ps, return_to: dd.id)
    assert_select "input[type=hidden][name=return_to][value=?]", dd.id.to_s
    # Scoped to the form: the sidebar already links to the editor.
    assert_select "form[action=?] a[href=?]", design.theme_paper_size_path(@theme, @ps),
                  design.edit_theme_paper_size_document_design_path(@theme, @ps, dd)
    patch design.theme_paper_size_path(@theme, @ps), params: { return_to: dd.id, paper_size: { top_margin_mm: 20 } }
    assert_redirected_to design.edit_theme_paper_size_document_design_path(@theme, @ps, dd)
  end

  test "return_to only honours a design on this paper size" do
    other = @theme.paper_sizes.create!(allow_another_size: true, size_name: "국판", width_mm: 148, height_mm: 210).document_designs.create!(doc_type: "chapter")
    patch design.theme_paper_size_path(@theme, @ps), params: { return_to: other.id, paper_size: { top_margin_mm: 20 } }
    assert_redirected_to design.theme_path(@theme)
  end

  test "a 422 keeps return_to" do
    dd = @ps.document_designs.create!(doc_type: "chapter")
    patch design.theme_paper_size_path(@theme, @ps), params: { return_to: dd.id, paper_size: { size_name: "" } }
    assert_response :unprocessable_entity
    assert_select "input[type=hidden][name=return_to][value=?]", dd.id.to_s
  end

  test "a nested or array return_to is ignored, not a 500" do
    dd = @ps.document_designs.create!(doc_type: "chapter")
    [ { a: "1" }, [ dd.id ] ].each do |nested|
      patch design.theme_paper_size_path(@theme, @ps), params: { return_to: nested, paper_size: { top_margin_mm: 20 } }
      assert_redirected_to design.theme_path(@theme), nested.inspect
    end
    get design.edit_theme_paper_size_path(@theme, @ps, return_to: { a: "1" })
    assert_response :success
    assert_select "input[type=hidden][name=return_to]", false
  end

  test "regenerate from the design editor returns to it; delete goes to the theme page" do
    dd = @ps.document_designs.create!(doc_type: "chapter")
    get design.edit_theme_paper_size_path(@theme, @ps, return_to: dd.id)
    assert_select "form[action=?] input[type=hidden][name=return_to][value=?]",
                  design.regenerate_theme_paper_size_path(@theme, @ps), dd.id.to_s
    post design.regenerate_theme_paper_size_path(@theme, @ps), params: { return_to: dd.id }
    assert_redirected_to design.edit_theme_paper_size_document_design_path(@theme, @ps, dd)
    post design.regenerate_theme_paper_size_path(@theme, @ps)
    assert_redirected_to design.edit_theme_paper_size_path(@theme, @ps)
    @theme.paper_sizes.create!(allow_another_size: true, size_name: "국판", width_mm: 148, height_mm: 210) # not its only size
    delete design.theme_paper_size_path(@theme, @ps), params: { return_to: dd.id }
    assert_redirected_to design.theme_path(@theme), "the editor would 404: its paper size is gone"
  end
end
