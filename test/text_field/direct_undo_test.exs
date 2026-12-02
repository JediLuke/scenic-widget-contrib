defmodule ScenicWidgets.TextField.DirectUndoTest do
  @moduledoc """
  Ctrl+Z and Ctrl+Shift+Z in a direct-mode field, and `:clear_history`.

  A direct-mode field kept an undo stack but bound the keys only in
  `:store_backed` mode, so every host had to route Ctrl+Z to the field as
  `{:action, :undo}` itself, and one that did not (TodoMe's New TODO dialog,
  T-75) had no undo at all. With `undo_keys: true` the field answers both
  keys while it holds the keyboard; without it, the chord stays the host's,
  so a host that already routes it does not undo twice. A host whose field outlives one piece of work (a dialog
  reused for the next draft) sends `{:action, :clear_history}` when the next
  one starts, so Ctrl+Z cannot bring back the text of the one before.
  """
  use ExUnit.Case, async: true

  alias ScenicWidgets.TextField.{Reducer, State}

  @font_path Path.expand("../../assets/fonts/IBMPlexMono-Regular.ttf", __DIR__)

  defp field(text, opts \\ []) do
    state =
      State.new(%{
        id: :field,
        frame: Widgex.Frame.new(%{pin: {0, 0}, size: {400, 200}}),
        initial_text: text,
        mode: :single_line,
        input_mode: :direct,
        focused: Keyword.get(opts, :focused, true),
        undo_keys: Keyword.get(opts, :undo_keys, true),
        font: %{name: :ibm_plex_mono, size: 16, path: @font_path}
      })

    # Focus long settled: a fresh focus_time drops every codepoint.
    %{state | cursor: {1, String.length(text) + 1}, focus_time: nil}
  end

  defp type(state, chars) do
    chars
    |> String.graphemes()
    |> Enum.reduce(state, fn char, acc ->
      {:event, {:text_changed, :field, _}, acc} =
        Reducer.process_input(acc, {:codepoint, {char, []}})

      acc
    end)
  end

  defp key(state, key, mods), do: Reducer.process_input(state, {:key, {key, 1, mods}})

  test "Ctrl+Z undoes the last edit and reports the text" do
    # A run of typing is one step: a word and the space after it (F-303).
    state = field("") |> type("ab cd")

    assert {:event, {:text_changed, :field, "ab "}, state} = key(state, :key_z, [:ctrl])
    assert State.get_text(state) == "ab "
  end

  test "a double-click word replaced by one key comes back with Ctrl+Z" do
    state = field("Book the ferry to Skye")
    state = %{state | selection: {{1, 19}, {1, 23}}, cursor: {1, 23}} |> type("x")
    assert State.get_text(state) == "Book the ferry to x"

    assert {:event, {:text_changed, :field, "Book the ferry to Skye"}, _} =
             key(state, :key_z, [:ctrl])
  end

  test "Ctrl+Shift+Z redoes, in either modifier order" do
    state = field("") |> type("ab")
    {:event, _, undone} = key(state, :key_z, [:ctrl])

    assert {:event, {:text_changed, :field, "ab"}, _} = key(undone, :key_z, [:ctrl, :shift])
    assert {:event, {:text_changed, :field, "ab"}, _} = key(undone, :key_z, [:shift, :ctrl])
  end

  test "with nothing to undo, Ctrl+Z is a no-op that reports nothing" do
    assert {:noop, _} = key(field("seed"), :key_z, [:ctrl])
  end

  test "an unfocused field does not undo" do
    state = field("") |> type("ab")
    state = %{state | focused: false}

    assert {:noop, state} = key(state, :key_z, [:ctrl])
    assert State.get_text(state) == "ab"
  end

  test "without undo_keys the field leaves the chord to its host" do
    state = field("", undo_keys: false) |> type("ab")

    assert {:noop, state} = key(state, :key_z, [:ctrl])
    assert {:noop, state} = key(state, :key_z, [:ctrl, :shift])
    assert State.get_text(state) == "ab"
  end

  test ":clear_history empties both stacks, so the next Ctrl+Z brings nothing back" do
    state = field("") |> type("old draft")
    {:event, _, state} = key(state, :key_z, [:ctrl])

    assert {:noop, state} = Reducer.process_action(state, :clear_history)
    assert state.undo_stack == [] and state.redo_stack == []
    assert State.get_text(state) == "old "

    assert {:noop, _} = key(state, :key_z, [:ctrl])
    assert {:noop, _} = key(state, :key_z, [:ctrl, :shift])
  end

  test "after :clear_history, edits made since undo as usual" do
    state = field("") |> type("old")
    {:noop, state} = Reducer.process_action(state, :clear_history)
    state = type(state, "!")

    assert {:event, {:text_changed, :field, "old"}, state} = key(state, :key_z, [:ctrl])
    assert {:noop, _} = key(state, :key_z, [:ctrl])
  end
end
