defmodule ScenicWidgets.ListSelectorReadOnlyTest do
  use ExUnit.Case, async: true

  alias ScenicWidgets.ListSelectorDialog.{State, Renderer}

  # Merlinex M-477 (F-383): a dialog that only shows a table (Help →
  # Keyboard Shortcuts) was a picker: OK dim and Enter dead until a row was
  # chosen, and a row press drew a "chosen" state that meant nothing. With
  # `read_only: true` no row is ever chosen or lit, OK works from the start,
  # and the keys scroll the list.
  defp state(opts \\ []) do
    items = for i <- 1..20, do: %{name: "Row #{i}", description: "does #{i}"}

    State.new(Map.merge(%{frame: %{size: {1600, 1300}}, read_only: true, items: items}, Map.new(opts)))
  end

  defp confirm_fill(state) do
    {confirm_x, confirm_y, _, _} = State.confirm_button_bounds(state)

    state
    |> Renderer.render()
    |> Scenic.Graph.find(fn _ -> true end)
    |> Enum.find(fn p ->
      p.module == Scenic.Primitive.RoundedRectangle and
        Map.get(p.transforms, :translate) == {confirm_x, confirm_y}
    end)
    |> then(& &1.styles.fill)
  end

  test "is off unless asked for, so a picker is unchanged" do
    plain = State.new(%{frame: %{size: {800, 600}}, items: [%{name: "A"}]})
    refute plain.read_only
    refute State.confirm_enabled?(plain)
    assert state().read_only
  end

  test "OK is drawn live from the start, with no row chosen" do
    s = state()
    assert s.selected_index == nil
    assert State.confirm_enabled?(s)
    assert confirm_fill(s) == {:color, Scenic.Color.to_rgba(s.theme.button_confirm)}

    plain = State.new(%{frame: %{size: {800, 600}}, items: [%{name: "A"}]})
    assert confirm_fill(plain) == {:color, Scenic.Color.to_rgba(plain.theme.button_confirm_disabled)}
  end

  test "no row lights under the pointer" do
    s = state()
    {x, y} = {s.dialog_x + 100, s.dialog_y + 75 + s.dimensions.list_padding + 10}
    assert State.hover_at(state(read_only: false), {x, y}) == 0
    assert State.hover_at(s, {x, y}) == nil
    assert State.wheel(s, {x, y}, -1).hover_index == nil
  end

  test "the keys scroll the list and never choose a row" do
    s = state()
    down = State.read_only_key(s, :key_down)
    assert down.scroll_offset == s.dimensions.item_height
    assert down.selected_index == nil
    assert State.read_only_key(down, :key_up).scroll_offset == 0
    assert State.read_only_key(s, :key_up).scroll_offset == 0

    last = State.read_only_key(s, :key_end)
    assert last.scroll_offset > 0
    assert State.read_only_key(last, :key_end) == last
    assert State.read_only_key(last, :key_home).scroll_offset == 0

    paged = State.read_only_key(s, :key_pagedown)
    assert paged.scroll_offset > down.scroll_offset
    assert State.read_only_key(paged, :key_pageup).scroll_offset == 0
    assert paged.selected_index == nil
  end
end
