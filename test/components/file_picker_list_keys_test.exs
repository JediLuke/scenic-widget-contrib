defmodule ScenicWidgets.FilePicker.ListKeysTest do
  # (QA B-263): Home / End / PgUp / PgDn move the Open picker's selection,
  # as in every list, and scroll the list to keep it in view.
  use ExUnit.Case, async: true

  alias ScenicWidgets.FilePicker.{Reducer, State}

  setup do
    dir = Path.join(System.tmp_dir!(), "file-picker-keys-#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    for i <- 1..60, do: File.write!(Path.join(dir, "f#{String.pad_leading("#{i}", 2, "0")}"), "")
    on_exit(fn -> File.rm_rf!(dir) end)

    state =
      State.new(%{
        frame: Widgex.Frame.new(pin: {0, 0}, size: {640, 480}),
        start_path: dir,
        mode: :open
      })

    {:ok, state: state}
  end

  defp press(state, key) do
    assert {:state, state} = Reducer.process_input(state, {:key, {key, 1, []}})
    state
  end

  # The selected row lies wholly inside the list's viewport.
  defp assert_selected_in_view(%State{selected_index: idx, scroll: scroll}) do
    top = idx * State.item_height() - scroll.offset_y
    assert top >= 0 and top + State.item_height() <= scroll.viewport_height
  end

  # Whole rows the list shows at once.
  defp page_rows(%State{scroll: scroll}), do: trunc(scroll.viewport_height / State.item_height())

  test "End selects the last row and scrolls it into view", %{state: state} do
    state = press(state, :key_end)
    assert state.selected_index == length(state.entries) - 1
    assert_selected_in_view(state)
  end

  test "Home selects the first row and scrolls back to the top", %{state: state} do
    state = state |> press(:key_end) |> press(:key_home)
    assert state.selected_index == 0
    assert state.scroll.offset_y == 0
  end

  test "PgDn and PgUp move by a page of rows, kept in view", %{state: state} do
    rows = page_rows(state)
    assert rows > 1 and length(state.entries) > 2 * rows

    down = press(state, :key_pagedown)
    assert down.selected_index == rows - 1
    assert_selected_in_view(down)

    further = press(down, :key_pagedown)
    assert further.selected_index == 2 * (rows - 1)
    assert_selected_in_view(further)

    up = press(further, :key_pageup)
    assert up.selected_index == rows - 1
    assert_selected_in_view(up)
  end

  test "PgDn stops at the last row, PgUp at the first", %{state: state} do
    last = length(state.entries) - 1
    assert press(press(state, :key_end), :key_pagedown).selected_index == last
    assert press(state, :key_pageup).selected_index == 0
  end

  test "a held PgDn repeats, as a held Down does", %{state: state} do
    down = press(state, :key_pagedown)
    assert {:state, repeated} = Reducer.process_input(down, {:key, {:key_pagedown, 2, []}})
    assert repeated.selected_index > down.selected_index
  end
end
