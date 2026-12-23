defmodule ScenicWidgets.IconMenu.SegmentedTest do
  use ExUnit.Case, async: true

  alias Scenic.{Graph, Primitive}
  alias ScenicWidgets.IconMenu.{Reducer, Renderer, State}
  alias ScenicWidgets.Menu.Dropdown
  alias ScenicWidgets.Menu.Model.{Section, Segmented, Select}
  alias Widgex.Frame

  @long %Segmented{
    id: "compare",
    label: "Compare",
    value: :since,
    options: [since: "Since branching", direct: "Directly"]
  }

  defp open(items) do
    state =
      State.new(%{
        frame: Frame.new(pin: {0, 0}, size: {35, 35}),
        align: :right,
        menus: [%{id: :only, icon: :vcs, items: items}],
        theme: %{icon_button_size: 35, max_dropdown_width: 900}
      })

    {:noop, state} = Reducer.handle_click(state, {5, 5})
    state
  end

  defp segments(state, seg) do
    bounds = state.dropdown_bounds.only.items[seg.id]
    Map.new(Dropdown.segment_bounds(seg, bounds, state.theme), fn {v, _l, b} -> {v, b} end)
  end

  defp middle(b), do: {b.x + b.width / 2, b.y + b.height / 2}

  test "a click on a choice sets it, tells the host, and leaves the menu open" do
    state = open([@long])
    choices = segments(state, @long)

    assert {:menu_value_changed, "compare", :direct, state} =
             Reducer.handle_click(state, middle(choices.direct))

    assert state.active_menu == :only
    assert State.find_item(state, "compare").value == :direct

    assert {:menu_value_changed, "compare", :since, _state} =
             Reducer.handle_click(state, middle(choices.since))
  end

  test "a click on the label or on the choice in force changes nothing" do
    state = open([@long])
    row = state.dropdown_bounds.only.items["compare"]
    assert {:noop, ^state} = Reducer.handle_click(state, {row.x + 5, row.y + 5})
    assert {:noop, ^state} = Reducer.handle_click(state, middle(segments(state, @long).since))
  end

  test "a disabled one does not answer" do
    seg = %{@long | enabled?: false}
    state = open([seg])
    assert {:noop, ^state} = Reducer.handle_click(state, middle(segments(state, seg).direct))
  end

  test "every choice has room for the longest label, and the menu for the row" do
    state = open([@long])
    row = state.dropdown_bounds.only.items["compare"]
    choices = segments(state, @long)
    text = 15 * state.theme.dropdown_font_size * 0.6
    assert choices.since.width >= text
    assert choices.since.x >= row.x + 8 + 7 * state.theme.dropdown_font_size * 0.6
  end

  test "short labels keep the control the width it was" do
    seg = %Segmented{id: "as", label: "As", value: :tree, options: [:tree, :list]}
    assert Dropdown.segmented_track_width(seg, %{dropdown_font_size: 13}) == 102
  end

  test "a menu is wide enough for a Select's label beside its box" do
    label = String.duplicate("m", 20)
    state = open([%Select{id: "s", label: label, value: 1, options: [1], option_width: 200}])
    font = state.theme.dropdown_font_size
    assert state.dropdown_bounds.only.items["s"].width >= 20 * font * 0.6 + 200 + 16
  end

  test "a section's heading does not light under the pointer" do
    state = open([%Section{id: "head", label: "HEAD"}, @long])
    row = state.dropdown_bounds.only.items["head"]
    {:noop, state} = Reducer.handle_cursor_pos(state, {row.x + 5, row.y + 5})
    [bg] = Graph.get(Renderer.initial_render(Graph.build(), state), {:item_bg, "head"})
    assert Primitive.get_style(bg, :fill) in [:clear, {:color, {:color_rgba, {0, 0, 0, 0}}}]
  end
end
