defmodule ScenicWidgets.TextField.DisplayMoveTest do
  # QA B-184: with word wrap on, Up/Down are sent to the store as absolute
  # positions. A second press before the store answers must step on from the
  # first press's target, not re-send it.
  use ExUnit.Case, async: true
  alias ScenicWidgets.TextField.{Reducer, Renderer, State}
  alias Widgex.Frame

  defp wrapped_state(lines) do
    State.new(%{
      id: :editor,
      frame: Frame.new(%{pin: {0, 0}, size: {500, 300}}),
      initial_text: Enum.join(lines, "\n"),
      wrap_mode: :word,
      input_mode: :store_backed,
      font: %{
        name: :ibm_plex_mono,
        size: 16,
        path: Path.expand("../../assets/fonts/IBMPlexMono-Regular.ttf", __DIR__)
      }
    })
    |> Map.put(:focused, true)
    |> Renderer.prepare_display_cache()
  end

  defp press(state, key, mods \\ []) do
    {:display_move, goal, action} =
      Reducer.input_to_buffer_action(state, {:key, {key, 1, mods}})

    {Reducer.begin_display_move(state, goal), action}
  end

  test "two Down presses before any snapshot move two rows" do
    state = wrapped_state(Enum.map(1..6, &"line #{&1}"))
    {state, first} = press(state, :key_down)
    {state, second} = press(state, :key_down)

    assert first == {:set_cursor, {2, 1}}
    assert second == {:set_cursor, {3, 1}}
    assert state.display_moves_in_flight == [{2, 1}, {3, 1}]
  end

  test "two Shift+Down presses before any snapshot select two rows" do
    state = wrapped_state(Enum.map(1..6, &"line #{&1}"))
    {state, _} = press(state, :key_down, [:shift])
    {_state, second} = press(state, :key_down, [:shift])

    assert second == {:select_to, {3, 1}}
  end

  test "a snapshot answering an earlier move keeps the caret on the newest target" do
    assert Reducer.settle_display_moves([{2, 1}, {3, 1}, {4, 1}], {2, 1}) ==
             {{4, 1}, [{3, 1}, {4, 1}]}

    assert Reducer.settle_display_moves([{3, 1}, {4, 1}], {4, 1}) == {{4, 1}, []}
  end

  test "a snapshot that answers no move in flight wins" do
    assert Reducer.settle_display_moves([{2, 1}, {3, 1}], {9, 4}) == {{9, 4}, []}
    assert Reducer.settle_display_moves(nil, {9, 4}) == {{9, 4}, []}
  end

  # QA B-190: the "… N lines" row under a folded header maps back to the
  # header, so one Down from the header used to land there and go nowhere.
  defp folded_state(lines, folds, mode) do
    State.new(%{
      id: :editor,
      frame: Frame.new(%{pin: {0, 0}, size: {500, 300}}),
      initial_text: Enum.join(lines, "\n"),
      input_mode: mode,
      folds: MapSet.new(folds),
      font: %{
        name: :ibm_plex_mono,
        size: 16,
        path: Path.expand("../../assets/fonts/IBMPlexMono-Regular.ttf", __DIR__)
      }
    })
    |> Map.put(:focused, true)
    |> Map.put(:cursor, {2, 1})
    |> Renderer.prepare_display_cache()
  end

  @folded ["defmodule A do", "  def x do", "    :ok", "  end", "end"]

  test "one Down from a folded header passes the fold, one Up comes back" do
    state = folded_state(@folded, [2], :store_backed)
    assert Renderer.fold_placeholder_row?(state, 3)
    refute Renderer.fold_placeholder_row?(state, 2)

    {state, down} = press(state, :key_down)
    assert down == {:set_cursor, {4, 1}}

    {_state, up} = press(state, :key_up)
    assert up == {:set_cursor, {2, 1}}
  end

  test "direct mode: one Down from a folded header passes the fold" do
    state = folded_state(@folded, [2], :direct)
    {:noop, moved} = Reducer.process_input(state, {:key, {:key_down, 1, []}})
    assert moved.cursor == {4, 1}
  end

  # QA B-204: Page Up/Down are Up/Down by a screenful of ROWS. The host used
  # to page by source lines, landing the caret inside a folded body.
  # 30 blocks of `def / a / b / end`, every def folded: each block draws as
  # header, "… 2 lines", end, so block k's rows are 2+3k, 3+3k and 4+3k.
  @blocks ["defmodule Big do"] ++
            Enum.flat_map(0..29, &["  def f#{&1} do", "    a", "    b", "  end"]) ++ ["end"]
  @headers Enum.map(0..29, &(2 + 4 * &1))

  # 304 / 16 px: a page is 19 rows.
  defp paged_state(cursor) do
    folded_state(@blocks, @headers, :store_backed)
    |> Map.put(:frame, Frame.new(%{pin: {0, 0}, size: {500, 304}}))
    |> Map.put(:cursor, cursor)
  end

  test "Page Down over folds counts rows and steps over a summary it lands on" do
    # Row 2 + 19 = row 21, block 6's summary: the caret goes on to its `end`.
    {_state, down} = press(paged_state({2, 1}), :key_pagedown)
    assert down == {:set_cursor, {29, 1}}
  end

  test "Page Up over folds lands on a drawn line, never in a folded body" do
    # The last line is row 92; 92 - 19 = row 73, block 23's `end`.
    {_state, up} = press(paged_state({122, 1}), :key_pageup)
    assert up == {:set_cursor, {97, 1}}
  end

  test "Page Down near the end stops on the last row; Shift selects" do
    {_state, down} = press(paged_state({106, 1}), :key_pagedown, [:shift])
    assert down == {:select_to, {122, 1}}
  end

  test "Page Down under word wrap moves a screen of rows, not of lines" do
    state = wrapped_state(Enum.map(1..40, &("L#{&1} " <> String.duplicate("word ", 40))))
    {moved, {:set_cursor, {line, _} = cursor}} = press(state, :key_pagedown)

    # 300 / 16 px: 18 rows down from row 1. Paging by lines would reach line 19.
    assert moved.goal_display_col == {cursor, {19, 1}}
    assert line > 1 and line < 19
  end

  test "without wrap or folds the store pages, by the rows the frame shows" do
    state =
      State.new(%{
        id: :editor,
        frame: Frame.new(%{pin: {0, 0}, size: {500, 304}}),
        initial_text: Enum.map_join(1..60, "\n", &"line #{&1}"),
        wrap_mode: :none,
        input_mode: :store_backed,
        font: %{
          name: :ibm_plex_mono,
          size: 16,
          path: Path.expand("../../assets/fonts/IBMPlexMono-Regular.ttf", __DIR__)
        }
      })
      |> Map.put(:focused, true)

    assert Reducer.input_to_buffer_action(state, {:key, {:key_pagedown, 1, []}}) ==
             {:move_cursor, :down, 19}

    assert Reducer.input_to_buffer_action(state, {:key, {:key_pageup, 1, [:shift]}}) ==
             {:select_text, :up, 19}
  end
end
