defmodule ScenicWidgets.SideNav.WheelHoverTest do
  # A wheel scroll moves the rows under a pointer that stays put: the hover
  # goes to the row now under the pointer, not along with the row it was on
  # (Merlinex M-253, F-186).
  use ExUnit.Case, async: true

  alias ScenicWidgets.SideNav.{Item, Reducer, State}
  alias Widgex.Frame

  defp tall_nav(props \\ %{}) do
    tree = for i <- 1..40, do: %Item{id: "row-#{i}", title: "row #{i}", type: :page}
    State.new(Map.merge(%{frame: Frame.new(pin: {0, 0}, size: {200, 100}), tree: tree}, props))
  end

  defp row_under(state, y) do
    content_y = y + state.scroll.offset_y

    {id, _bounds} =
      Enum.find(state.item_bounds, fn {_id, b} -> content_y >= b.y and content_y <= b.y + b.height end)

    id
  end

  test "after a wheel scroll the row under the still pointer is hovered" do
    point = {50, 40}
    state = tall_nav()
    hovered = State.hover_at(state, point)
    before = row_under(state, 40)
    assert hovered.hovered_id == before

    assert {:scroll_changed, scrolled} = Reducer.handle_scroll_input(hovered, {{0, -3}, point})
    after_scroll = State.hover_at(scrolled, point)

    assert after_scroll.hovered_id == row_under(scrolled, 40)
    refute after_scroll.hovered_id == before
  end

  test "a point over no row hovers none" do
    state = tall_nav() |> State.hover_row("row-2")
    assert State.hover_at(state, {50, 10_000}).hovered_id == nil
  end

  test "with pointer?: false no row lights up" do
    state = tall_nav(%{pointer?: false})
    assert State.hover_at(state, {50, 40}).hovered_id == nil
  end
end
