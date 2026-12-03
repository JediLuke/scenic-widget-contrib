defmodule ScenicWidgets.SideNav.PageKeysTest do
  use ExUnit.Case, async: true

  alias ScenicWidgets.SideNav
  alias ScenicWidgets.SideNav.{Item, State}
  alias Widgex.Frame

  # 40 rows of 28 px in a 300-px frame: ten rows show, a page is nine.
  defp state(focused_id) do
    tree = for n <- 1..40, do: %Item{id: "row-#{n}", title: "row #{n}", type: :page}
    state = State.new(%{frame: Frame.new(pin: {0, 0}, size: {200, 300}), tree: tree})
    %{state | focused: true, focused_id: focused_id}
  end

  defp scene(focused_id), do: %Scenic.Scene{assigns: %{state: state(focused_id)}}

  # Merlinex M-494 (F-399): PageDown/PageUp walk a long group a page at a
  # time, and the row reached is scrolled into view.
  test "PageDown moves the outline a page of rows and scrolls it into view" do
    state = SideNav.Reducer.handle_key_page_down(state("row-1"))
    assert state.focused_id == "row-10"

    state = SideNav.Reducer.handle_key_page_down(state)
    assert state.focused_id == "row-19"
    # row 19 ends at 532 px: the 300-px frame has scrolled to show it.
    assert state.scroll.offset_y >= 532 - 300
  end

  test "PageUp moves the outline a page of rows up" do
    assert SideNav.Reducer.handle_key_page_up(state("row-30")).focused_id == "row-21"
  end

  test "paging stops at the first and the last row" do
    assert SideNav.Reducer.handle_key_page_down(state("row-36")).focused_id == "row-40"
    assert SideNav.Reducer.handle_key_page_up(state("row-4")).focused_id == "row-1"
  end

  # The host keeps a modified PageDown (Merlinex leaves none bound, but a
  # keystroke should move one thing).
  test "PageDown and PageUp with a modifier are not the side nav's" do
    scene = scene("row-5")

    for key <- [:key_pagedown, :key_pageup], mods <- [[:ctrl], [:shift], [:alt]] do
      assert {:noreply, ^scene} = SideNav.handle_input({:key, {key, 1, mods}}, nil, scene)
    end
  end
end
