defmodule ScenicWidgets.ListSelectorKeysInViewTest do
  use ExUnit.Case, async: true

  alias ScenicWidgets.ListSelectorDialog.State

  # Up and Down move the selection; the list scrolls so the selected row is
  # always drawn whole, or Enter confirms a row the user never saw
  # (Merlinex M-119, F-079).

  defp state(n \\ 30) do
    items = for i <- 1..n, do: %{name: "Row #{i}"}
    State.new(%{frame: %{size: {1600, 1300}}, items: items})
  end

  # The selected row's top and bottom in the list's drawn window, as the
  # renderer places it (`item_y = list_padding + idx * item_height - scroll_offset`).
  defp drawn_whole?(s) do
    d = s.dimensions
    top = d.list_padding + s.selected_index * d.item_height - s.scroll_offset
    top >= 0 and top + d.item_height <= d.list_height
  end

  defp press(s, f, times), do: Enum.reduce(1..times, s, fn _, acc -> f.(acc) end)

  test "Down past the visible rows scrolls each selected row into view" do
    s = state()
    Enum.reduce(1..29, s, fn i, acc ->
      acc = State.select_next(acc)
      assert drawn_whole?(acc), "row #{acc.selected_index} out of view after #{i} Downs (offset #{acc.scroll_offset})"
      acc
    end)
  end

  test "Down to the last row and Up back to the first keeps the selection in view" do
    s = press(state(), &State.select_next/1, 40)
    assert s.selected_index == 29
    assert drawn_whole?(s)

    s = Enum.reduce(1..40, s, fn _, acc ->
      acc = State.select_previous(acc)
      assert drawn_whole?(acc), "row #{acc.selected_index} out of view (offset #{acc.scroll_offset})"
      acc
    end)

    assert s.selected_index == 0
    assert s.scroll_offset == 0
  end

  test "a selection already in view does not move the list" do
    s = state()
    s = press(s, &State.select_next/1, 3)
    assert s.selected_index == 2
    assert s.scroll_offset == 0
  end

  test "after the wheel scrolled the selection away, Down brings it back" do
    s = state() |> State.select_next()
    s = State.scroll(s, 400)
    s = State.select_next(s)
    assert s.selected_index == 1
    assert drawn_whole?(s)
  end

  test "a short list never scrolls" do
    s = press(state(3), &State.select_next/1, 5)
    assert s.selected_index == 2
    assert s.scroll_offset == 0
  end

  test "a key scroll drops the hover: the row under a still pointer has changed" do
    s = state() |> State.set_hover(1)
    s = press(s, &State.select_next/1, 6)
    assert s.scroll_offset > 0
    assert s.hover_index == nil
  end
end
