defmodule ScenicWidgets.TextField.WordAndDocumentKeysTest do
  # A direct-mode field moved one character on Ctrl+Left/Right and ignored
  # Ctrl+Home/End (the plain Home/End clauses match no modifier), so a user
  # pressing Ctrl+End to append typed into the middle of a word (Merlinex
  # M-23, F-005). The store-backed path already maps these to word and
  # document moves; the direct path now does the same, with the boundaries
  # Ctrl+Backspace uses.
  use ExUnit.Case, async: true

  alias ScenicWidgets.TextField.{Reducer, State}

  defp key(state, name, mods) do
    {_, new_state} = Reducer.process_input(state, {:key, {name, 1, mods}})
    new_state
  end

  defp at(text, cursor), do: %{built_with(text) | cursor: cursor}

  test "Ctrl+Left moves to the start of the word before the caret" do
    state = at("one two three", {1, 14})

    assert key(state, :key_left, [:ctrl]).cursor == {1, 9}
    assert state |> key(:key_left, [:ctrl]) |> key(:key_left, [:ctrl]) |> Map.get(:cursor) == {1, 5}
  end

  test "Ctrl+Right moves past the word after the caret and its spaces" do
    state = at("one two three", {1, 1})

    assert key(state, :key_right, [:ctrl]).cursor == {1, 5}
    assert state |> key(:key_right, [:ctrl]) |> key(:key_right, [:ctrl]) |> Map.get(:cursor) == {1, 9}
  end

  test "Ctrl+Left at a line's start goes to the end of the line above; Ctrl+Right at its end to the next" do
    assert key(at("ab\ncd", {2, 1}), :key_left, [:ctrl]).cursor == {1, 3}
    assert key(at("ab\ncd", {1, 3}), :key_right, [:ctrl]).cursor == {2, 1}
  end

  test "plain Left and Right still move one character" do
    assert key(at("one two", {1, 5}), :key_left, []).cursor == {1, 4}
    assert key(at("one two", {1, 5}), :key_right, []).cursor == {1, 6}
  end

  test "Ctrl+Shift+Left selects the word before the caret" do
    state = key(at("one two", {1, 8}), :key_left, [:ctrl, :shift])

    assert state.cursor == {1, 5}
    assert state.selection == {{1, 8}, {1, 5}}
  end

  test "Ctrl+End goes to the end of the text and Ctrl+Home to its start" do
    state = at("first line\nsecond", {1, 5})

    assert key(state, :key_end, [:ctrl]).cursor == {2, 7}
    assert key(at("first line\nsecond", {2, 3}), :key_home, [:ctrl]).cursor == {1, 1}
  end

  test "Ctrl+Shift+End selects to the end of the text" do
    state = key(at("first line\nsecond", {1, 5}), :key_end, [:ctrl, :shift])

    assert state.cursor == {2, 7}
    assert state.selection == {{1, 5}, {2, 7}}
  end

  test "plain Home and End still stay on the caret's line" do
    assert key(at("first line\nsecond", {1, 5}), :key_end, []).cursor == {1, 11}
    assert key(at("first line\nsecond", {2, 3}), :key_home, []).cursor == {2, 1}
  end

  defp built_with(text) do
    State.new(%{
      id: :body,
      frame: Widgex.Frame.new(%{pin: {0, 0}, size: {420, 120}}),
      input_mode: :direct,
      initial_text: text,
      focused: true,
      font: %{
        name: :ibm_plex_mono,
        size: 16,
        path: Path.expand("../../assets/fonts/IBMPlexMono-Regular.ttf", __DIR__)
      }
    })
  end
end
