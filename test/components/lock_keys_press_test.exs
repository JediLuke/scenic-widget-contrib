defmodule ScenicWidgets.LockKeysPressTest do
  # With Caps Lock or Num Lock on, the driver lists the lock in a press's
  # modifiers. MenuBar and SideNav match a plain press as `[]`, so they drop
  # the locks at the door (`ScenicWidgets.LockKeys.normalize_press/1`) and a
  # press on a menu header or a chevron works with a lock on (Merlinex M-561,
  # F-462).
  use ExUnit.Case, async: true

  alias ScenicWidgets.LockKeys

  test "a press or release with a lock on is the plain press" do
    for lock <- [[:caps_lock], [:num_lock], [:caps_lock, :num_lock]], action <- [0, 1] do
      assert LockKeys.normalize_press({:cursor_button, {:btn_left, action, lock, {22, 20}}}) ==
               {:cursor_button, {:btn_left, action, [], {22, 20}}}
    end
  end

  test "a real modifier stays, without the lock" do
    assert LockKeys.normalize_press({:cursor_button, {:btn_left, 1, [:caps_lock, :shift], {1, 2}}}) ==
             {:cursor_button, {:btn_left, 1, [:shift], {1, 2}}}

    assert LockKeys.normalize_press({:cursor_button, {:btn_right, 1, [:ctrl], {1, 2}}}) ==
             {:cursor_button, {:btn_right, 1, [:ctrl], {1, 2}}}
  end

  test "keys, codepoints and pointer moves pass as they are" do
    for input <- [{:key, {:key_c, 1, [:caps_lock, :ctrl]}}, {:codepoint, {"A", [:caps_lock]}}, {:cursor_pos, {3, 4}}] do
      assert LockKeys.normalize_press(input) == input
    end
  end
end
