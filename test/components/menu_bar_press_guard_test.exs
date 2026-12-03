defmodule ScenicWidgets.MenuBar.PressGuardTest do
  # The press the bar swallows just after an item was chosen (Merlinex M-288,
  # F-218; M-307, F-234): only the second press of a double-click on the
  # item, i.e. one on the item's own row as the menu stood when it was chosen
  # (a hand drifts, 5 px and more), or within 4 px of the press that chose
  # it. Any other press in the guard's window (a prompt or dialog the item
  # opened, another row) is passed on to what is under it.
  use ExUnit.Case, async: true

  alias ScenicWidgets.MenuBar
  alias ScenicWidgets.MenuBar.State

  # File's dropdown: "New" is the row x 5..145, y 45..75; "Open..." y 75..105.
  @item_point {75, 60}

  defp closed_bar do
    State.new(%{
      frame: %{pin: %{x: 0, y: 0}, size: %{width: 600, height: 40}},
      menu_map: %{file: {"File", [{"new", "New"}, {"open", "Open..."}]}}
    })
  end

  defp chosen(point \\ @item_point), do: {point, %{closed_bar() | active_menu: :file}, "new"}

  test "the open menu's item under a press is the one the press chooses" do
    open = %{closed_bar() | active_menu: :file}
    assert State.item_at(open, {75, 60}) == "new"
    assert State.item_at(open, {75, 90}) == "open"
    assert State.item_at(open, {300, 60}) == nil
    assert State.item_at(closed_bar(), {75, 60}) == nil
  end

  test "the second press of a double-click, at the item's point, is swallowed" do
    assert MenuBar.press_swallowed?(closed_bar(), chosen(), {75, 60})
    assert MenuBar.press_swallowed?(closed_bar(), chosen(), {78, 57})
  end

  test "a second press that drifted 5 px or more on the item's row is swallowed (F-234)" do
    assert MenuBar.press_swallowed?(closed_bar(), chosen(), {75, 65})
    assert MenuBar.press_swallowed?(closed_bar(), chosen(), {79, 65})
    assert MenuBar.press_swallowed?(closed_bar(), chosen(), {120, 48})
  end

  test "near the row's edge the 4 px box still holds across into the next row" do
    assert MenuBar.press_swallowed?(closed_bar(), chosen({75, 74}), {75, 77})
    refute MenuBar.press_swallowed?(closed_bar(), chosen({75, 74}), {75, 85})
  end

  test "a press away from the item's row (a prompt's button, another row) is passed on" do
    refute MenuBar.press_swallowed?(closed_bar(), chosen(), {700, 600})
    refute MenuBar.press_swallowed?(closed_bar(), chosen(), {75, 90})
    refute MenuBar.press_swallowed?(closed_bar(), chosen(), {160, 60})
  end

  test "a press on a header is not swallowed: it opens that menu" do
    refute MenuBar.press_swallowed?(closed_bar(), chosen({20, 22}), {20, 20})
  end

  # A slow triple-click on the item (Merlinex M-524, F-428): each swallowed
  # press starts the guard's window again, so a third press within the
  # window of the second (but past the first's) is swallowed too.
  describe "a swallowed press starts the window again" do
    defp guarded_scene(ref, ms) do
      %Scenic.Scene{
        assigns: %{
          data: %{ignore_press_after_item_ms: ms},
          state: closed_bar(),
          press_guard: {:armed, ref, chosen()}
        }
      }
    end

    defp press(scene, point),
      do: MenuBar.handle_input({:cursor_button, {:btn_left, 1, [], point}}, nil, scene)

    test "the swallowed press's guard has a new window, and the first window ends nothing" do
      old = make_ref()
      {:noreply, scene} = press(guarded_scene(old, 60), {76, 61})
      assert {:until_release, new, _chosen} = scene.assigns.press_guard
      refute new == old

      # The first window's timer is stale: the guard stays up.
      assert {:noreply, ^scene} = MenuBar.handle_info({:end_press_guard, old}, scene)

      # The new window ends 60 ms after the swallowed press.
      assert_receive {:end_press_guard, ^new}, 200
    end

    test "the release arms the guard again on the new window" do
      {:noreply, scene} = press(guarded_scene(make_ref(), 60), {76, 61})
      {:until_release, new, chosen} = scene.assigns.press_guard

      {:noreply, scene} =
        MenuBar.handle_input({:cursor_button, {:btn_left, 0, [], {76, 61}}}, nil, scene)

      assert scene.assigns.press_guard == {:armed, new, chosen}
    end
  end
end
