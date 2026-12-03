defmodule ScenicWidgets.ListSelectorPageKeysTest do
  use ExUnit.Case, async: true

  alias ScenicWidgets.ListSelectorDialog.State

  # Home, End, PageUp and PageDown move the selection through a long list
  # as the sidebar's SideNav does, so a row far down is reachable without a
  # press per row (Merlinex M-242, F-178). The selected row stays drawn whole.

  defp state(n \\ 300) do
    items = for i <- 1..n, do: %{name: "Row #{i}"}
    State.new(%{frame: %{size: {1600, 1300}}, items: items})
  end

  defp drawn_whole?(s) do
    d = s.dimensions
    top = d.list_padding + s.selected_index * d.item_height - s.scroll_offset
    top >= 0 and top + d.item_height <= d.list_height
  end

  test "End selects the last row and scrolls to it; Home goes back to the first" do
    s = State.select_last(state())
    assert s.selected_index == 299
    assert drawn_whole?(s)

    s = State.select_first(s)
    assert s.selected_index == 0
    assert s.scroll_offset == 0
  end

  test "PageDown moves the selection by the rows a list height shows, PageUp back" do
    page = State.page_rows(state())
    assert page >= 1

    s = State.select_next(state())
    s = State.select_page_down(s)
    assert s.selected_index == page
    assert drawn_whole?(s)

    s = State.select_page_down(s)
    assert s.selected_index == 2 * page
    assert drawn_whole?(s)

    s = State.select_page_up(s)
    assert s.selected_index == page
    assert drawn_whole?(s)
  end

  test "pages stop at the ends" do
    s = Enum.reduce(1..200, state(), fn _, acc -> State.select_page_down(acc) end)
    assert s.selected_index == 299
    assert drawn_whole?(s)

    s = Enum.reduce(1..200, s, fn _, acc -> State.select_page_up(acc) end)
    assert s.selected_index == 0
    assert s.scroll_offset == 0
  end

  test "with nothing selected, PageDown and End select from the top, PageUp and Home the first row" do
    assert State.select_page_down(state()).selected_index == State.page_rows(state())
    assert State.select_page_up(state()).selected_index == 0
    assert State.select_last(state(5)).selected_index == 4
    assert State.select_first(state(5)).selected_index == 0
  end

  test "an empty list selects nothing" do
    for f <- [&State.select_first/1, &State.select_last/1, &State.select_page_down/1, &State.select_page_up/1] do
      assert f.(state(0) |> Map.put(:items, [])).selected_index == nil
    end
  end
end
