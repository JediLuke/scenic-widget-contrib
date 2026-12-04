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

  # Merlinex M-571 (F-471): Scenic still has the pointer over the row it last
  # sent a :cursor_pos to, so the first move after the wheel sends a leave for
  # that row, not for the row the wheel lit.
  test "after a wheel scroll a leave from the row Scenic had the pointer on clears the hover" do
    point = {50, 40}
    state = tall_nav()
    on_row = State.pointer_on(state, row_under(state, 40))
    assert {:scroll_changed, scrolled} = Reducer.handle_scroll_input(on_row, {{0, -3}, point})
    lit = State.hover_at(scrolled, point)
    refute lit.hovered_id in [nil, on_row.pointer_row]

    # The pointer goes straight off the nav: no :cursor_pos of ours first.
    left = State.leave_row(lit, on_row.pointer_row)
    assert left.hovered_id == nil
    assert left.pointer_row == nil
  end

  # A guard for M-571's `pointer_row`: this behaviour held before it too
  # (red there only because `State.pointer_on/2` did not exist).
  test "after a wheel scroll a move onto a row keeps that row lit through the old row's leave" do
    point = {50, 40}
    state = tall_nav()
    old_row = row_under(state, 40)
    assert {:scroll_changed, scrolled} =
             Reducer.handle_scroll_input(State.pointer_on(state, old_row), {{0, -3}, point})

    lit = State.hover_at(scrolled, point)
    new_row = row_under(scrolled, 42)
    # Scenic sends the :cursor_pos for the row moved onto, then the old row's leave.
    moved = lit |> State.pointer_on(new_row) |> State.leave_row(old_row)
    assert moved.hovered_id == new_row
    assert moved.pointer_row == new_row
  end

  # Merlinex M-585 (F-483): the rows' hit area reaches under the vertical
  # scrollbar, so a wheel turned with the pointer on the bar lit the row
  # beside it, and with `pointer_row` nil (Scenic had the bar under the
  # pointer) no leave cleared it.
  test "a wheel turned with the pointer on the scrollbar lights no row" do
    # 200 px wide: the bar's track is x 186..198, y 2..98.
    for point <- [{192, 40}, {187, 90}, {197, 3}] do
      state = State.pointer_on(tall_nav(), nil)
      assert {:scroll_changed, scrolled} = Reducer.handle_scroll_input(state, {{0, -3}, point})
      assert State.hover_at(scrolled, point).hovered_id == nil
    end
  end

  test "a wheel turned just left of the scrollbar still lights the row under the pointer" do
    point = {184, 40}
    state = tall_nav()
    assert {:scroll_changed, scrolled} = Reducer.handle_scroll_input(state, {{0, -3}, point})
    assert State.hover_at(scrolled, point).hovered_id == row_under(scrolled, 40)
  end

  test "a nav too short to scroll draws no bar, so its right edge is a row's" do
    tree = for i <- 1..3, do: %Item{id: "row-#{i}", title: "row #{i}", type: :page}
    state = State.new(%{frame: Frame.new(pin: {0, 0}, size: {200, 300}), tree: tree})
    assert State.hover_at(state, {192, 10}).hovered_id == "row-1"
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
