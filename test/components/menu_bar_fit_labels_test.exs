defmodule ScenicWidgets.MenuBar.FitLabelsTest do
  # A dropdown is as wide as its widest label (Merlinex M-449, F-359): with
  # the default 150 px, "Toggle Collections", "Keyboard Shortcuts" and
  # "(No recent memexes)" were cut with "...", and a sub-menu's arrow sat
  # on the dots of "Recent Memexes".
  use ExUnit.Case, async: true

  alias Scenic.Graph
  alias ScenicWidgets.MenuBar.{Api, OptimizedRenderizer, State, TextHelper}

  @frame %{pin: %{x: 0, y: 0}, size: %{width: 600, height: 40}}

  @menu_map %{
    file: {"File", [{"new", "New"}, :separator,
                    {:sub_menu, "Recent Memexes", [{"none", "(No recent memexes)", :disabled}]}]},
    view: {"View", [{"toggle", "Toggle Collections", &:erlang.time/0}]},
    help: {"Help", [{"keys", "Keyboard Shortcuts"}]}
  }

  defp width(label, state),
    do: TextHelper.measure_text(label, font: state.theme.font, font_size: state.theme.font_size) |> elem(1)

  defp drawn_texts(state) do
    graph = OptimizedRenderizer.initial_render(Graph.build(), state)

    graph.primitives
    |> Map.values()
    |> Enum.filter(&(&1.module == Scenic.Primitive.Text))
    |> Enum.map(& &1.data)
  end

  test "no dropdown or sub-menu label is cut" do
    state = State.new(%{frame: @frame, menu_map: @menu_map})
    texts = drawn_texts(state)

    for label <- ["Toggle Collections", "Keyboard Shortcuts", "Recent Memexes", "(No recent memexes)"] do
      assert label in texts
    end

    refute Enum.any?(texts, &String.ends_with?(&1, "..."))
  end

  test "the dropdown leaves the sub-menu arrow its room right of the widest label" do
    state = State.new(%{frame: @frame, menu_map: @menu_map})
    pad = state.theme.padding
    widest = Enum.max(Enum.map(["Toggle Collections", "Keyboard Shortcuts", "Recent Memexes", "(No recent memexes)"], &width(&1, state)))

    # Label from x = 2 × padding; the arrow from sub_menu_width - padding - 20.
    assert 2 * pad + widest <= state.theme.sub_menu_width - pad - 20
    assert state.theme.max_text_width >= widest
  end

  test "short labels keep the theme's width, and a theme's wider width is kept" do
    short = %{file: {"File", [{"new", "New"}, {"quit", "Quit"}]}}
    assert State.new(%{frame: @frame, menu_map: short}).theme.sub_menu_width == 150
    assert State.new(%{frame: @frame, menu_map: short}).theme.max_text_width == 120

    wide = State.new(%{frame: @frame, menu_map: @menu_map, theme: %{sub_menu_width: 400, max_text_width: 360}})
    assert wide.theme.sub_menu_width == 400
    assert wide.theme.max_text_width == 360
  end

  test "an item at the far right of a widened dropdown is still hit" do
    state = %{State.new(%{frame: @frame, menu_map: @menu_map}) | active_menu: :help}
    %{x: x, width: w} = state.dropdown_bounds[:help]
    assert w == state.theme.sub_menu_width
    assert State.item_at(state, {x + w - state.theme.padding - 2, 40 + state.theme.padding + 15}) == "keys"
  end

  test "a menu map given later through the Api widens the dropdowns too" do
    state = State.new(%{frame: @frame, menu_map: %{file: {"File", [{"new", "New"}]}}})
    assert state.theme.sub_menu_width == 150
    state = Api.update_menu_map(state, @menu_map)
    assert "Keyboard Shortcuts" in drawn_texts(state)
  end
end
