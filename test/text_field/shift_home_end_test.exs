defmodule ScenicWidgets.TextField.ShiftHomeEndTest do
  @moduledoc """
  Shift+Home and Shift+End in a direct-mode field.

  The direct-mode Home and End clauses matched only an unmodified key, so a
  shifted Home or End fell through every clause: nothing was selected, the
  caret did not move, and the next typed character was spliced in where the
  caret stood (TodoMe T-72). They now select to the start or the end of the
  caret's line, extending a selection already there, as Shift+Left and
  Shift+Right do.
  """
  use ExUnit.Case, async: true

  alias ScenicWidgets.TextField.{Reducer, Renderer, State}

  @font_path Path.expand("../../assets/fonts/IBMPlexMono-Regular.ttf", __DIR__)

  defp field(text, mode, cursor) do
    state =
      State.new(%{
        id: :field,
        frame: Widgex.Frame.new(%{pin: {0, 0}, size: {400, 200}}),
        initial_text: text,
        mode: mode,
        input_mode: :direct,
        focused: true,
        font: %{name: :ibm_plex_mono, size: 16, path: @font_path}
      })

    # Focus long settled: a fresh focus_time drops every codepoint for a
    # moment, and the typing assertions would fail for the wrong reason.
    %{state | cursor: cursor, focus_time: nil}
  end

  defp key(state, key, mods) do
    {_, state} = Reducer.process_input(state, {:key, {key, 1, mods}})
    state
  end

  defp type(state, char) do
    {:event, {:text_changed, :field, text}, state} =
      Reducer.process_input(state, {:codepoint, {char, []}})

    {text, state}
  end

  defp selection_rows(state) do
    graph = Renderer.initial_render(Scenic.Graph.build(), state)

    graph.primitives
    |> Map.values()
    |> Enum.flat_map(fn
      %{id: {:selection_highlight, row}} -> [row]
      _ -> []
    end)
  end

  describe "a one-line field" do
    test "Shift+End from the start selects the line, and a typed character replaces it" do
      state = field("cobalt", :single_line, {1, 1}) |> key(:key_end, [:shift])

      assert state.selection == {{1, 1}, {1, 7}}
      assert state.cursor == {1, 7}
      assert selection_rows(state) != [], "the selection must be drawn"

      assert {"W", _} = type(state, "W")
    end

    test "Shift+Home from the end selects the line, and a typed character replaces it" do
      state = field("abc", :single_line, {1, 4}) |> key(:key_home, [:shift])

      assert state.selection == {{1, 4}, {1, 1}}
      assert state.cursor == {1, 1}
      assert {"Q", _} = type(state, "Q")
    end

    test "Ctrl+C copies what Shift+Home selected" do
      state = field("Plan the cobalt expedition", :single_line, {1, 9})
      state = key(state, :key_home, [:shift])

      assert {:event, {:clipboard_copy, :field, "Plan the"}, _} =
               Reducer.process_input(state, {:key, {:key_c, 1, [:ctrl]}})
    end

    test "Shift+End extends a selection Shift+Left started, from the same anchor" do
      state =
        field("abcdef", :single_line, {1, 4})
        |> key(:key_left, [:shift])
        |> key(:key_end, [:shift])

      assert state.selection == {{1, 4}, {1, 7}}
    end
  end

  describe "a multi-line field" do
    test "Shift+End selects to the end of the caret's line only" do
      state = field("first line\nsecond line", :multi_line, {1, 1}) |> key(:key_end, [:shift])

      assert state.selection == {{1, 1}, {1, 11}}
      assert selection_rows(state) == [1]
      assert {"Z\nsecond line", _} = type(state, "Z")
    end

    test "Shift+Home selects to the start of the caret's line only" do
      state = field("first line\nsecond line", :multi_line, {2, 7}) |> key(:key_home, [:shift])

      assert state.selection == {{2, 7}, {2, 1}}
      assert {"first line\nY line", _} = type(state, "Y")
    end
  end

  describe "unchanged" do
    test "plain Home and End move the caret and drop a selection" do
      state = field("abcdef", :single_line, {1, 4}) |> key(:key_left, [:shift])
      assert state.selection != nil

      home = key(state, :key_home, [])
      assert {home.cursor, home.selection} == {{1, 1}, nil}

      ending = key(state, :key_end, [])
      assert {ending.cursor, ending.selection} == {{1, 7}, nil}
    end

    test "Shift+Left and Shift+Right still select one character" do
      state = field("abcdef", :single_line, {1, 4})
      assert key(state, :key_left, [:shift]).selection == {{1, 4}, {1, 3}}
      assert key(state, :key_right, [:shift]).selection == {{1, 4}, {1, 5}}
    end

    test "an unfocused field ignores Shift+Home and Shift+End" do
      state = %{field("abc", :single_line, {1, 2}) | focused: false}

      for k <- [:key_home, :key_end] do
        next = key(state, k, [:shift])
        assert {next.cursor, next.selection} == {{1, 2}, nil}
      end
    end
  end
end
