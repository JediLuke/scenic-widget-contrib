defmodule ScenicWidgets.SideNav.PointerTest do
  # `pointer?: false`: a host's modal covers the nav, so the wheel scrolls
  # nothing and no row is drawn hovered (Merlinex M-344, F-264).
  use ExUnit.Case, async: true

  alias ScenicWidgets.SideNav.{Api, Item, Reducer, State}
  alias Widgex.Frame

  defp tall_nav(props \\ %{}) do
    tree = for i <- 1..40, do: %Item{id: "row-#{i}", title: "row #{i}", type: :page}
    State.new(Map.merge(%{frame: Frame.new(pin: {0, 0}, size: {200, 100}), tree: tree}, props))
  end

  test "the pointer reaches a nav by default: the wheel scrolls it and a row lights up" do
    state = tall_nav()

    assert state.pointer?
    assert {:scroll_changed, scrolled} = Reducer.handle_scroll_input(state, {{0, -3}, {10, 10}})
    assert scrolled.scroll.offset_y > 0
    assert State.hover_row(state, "row-2").hovered_id == "row-2"
  end

  test "with pointer?: false the wheel moves nothing and no row lights up" do
    state = tall_nav(%{pointer?: false})

    for payload <- [{{0, -3}, {10, 10}}, {0, -3, 10, 10}, {0, -3}] do
      assert {:noop, ^state} = Reducer.handle_scroll_input(state, payload)
    end

    assert State.hover_row(state, "row-2").hovered_id == nil
  end

  test "a host's update takes the pointer away, dropping the hover, and gives it back" do
    state = tall_nav() |> State.hover_row("row-2")
    data = %{frame: state.frame, tree: state.tree}

    covered = Api.take_update(state, Map.put(data, :pointer?, false))
    refute covered.pointer?
    assert covered.hovered_id == nil

    uncovered = Api.take_update(covered, data)
    assert uncovered.pointer?
    assert {:scroll_changed, _} = Reducer.handle_scroll_input(uncovered, {{0, -3}, {10, 10}})
  end
end
