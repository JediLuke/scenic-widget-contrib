defmodule ScenicWidgets.MenuBar.OpenCloseTest do
  use ExUnit.Case, async: true

  alias ScenicWidgets.MenuBar

  # A host with `notify_open_close: true` hears when a menu opens from none
  # and when the last one closes, so it can give a field blurred by the
  # header press its keys back (Merlinex M-142). Moving between open menus
  # is neither.

  test "a menu opening from none is :menu_opened" do
    assert MenuBar.open_close_event(nil, :menu_0_file) == {:menu_opened, :menu_0_file}
  end

  test "the last menu closing is :menu_closed" do
    assert MenuBar.open_close_event(:menu_0_file, nil) == {:menu_closed, :menu_0_file}
  end

  test "moving from one open menu to another, or nothing open, sends nothing" do
    assert MenuBar.open_close_event(:menu_0_file, :menu_1_view) == nil
    assert MenuBar.open_close_event(nil, nil) == nil
  end
end
