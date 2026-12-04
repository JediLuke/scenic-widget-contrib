defmodule ScenicWidgets.TextField.UnindentTest do
  # Shift+Tab in a direct-mode multi-line field did nothing: only the
  # store-backed path (Quillex's buffer) turned it into `{:unindent, n}`, and
  # no direct-mode clause matched it (Merlinex M-592, F-490). Now it takes one
  # indentation unit (a leading tab, or up to tab_width leading spaces) off
  # the caret's line, or off every line a selection touches, as Quillex does.
  use ExUnit.Case, async: true

  alias ScenicWidgets.TextField.{Reducer, State}

  defp shift_tab(state), do: Reducer.process_input(state, {:key, {:key_tab, 1, [:shift]}})

  defp at(text, cursor, opts \\ []) do
    %{
      State.new(%{
        id: :body,
        mode: Keyword.get(opts, :mode, :multi_line),
        frame: Widgex.Frame.new(%{pin: {0, 0}, size: {420, 120}}),
        input_mode: :direct,
        initial_text: text,
        focused: true,
        shift_tab_unindents: Keyword.get(opts, :shift_tab_unindents, true),
        font: %{
          name: :ibm_plex_mono,
          size: 16,
          path: Path.expand("../../assets/fonts/IBMPlexMono-Regular.ttf", __DIR__)
        }
      })
      | cursor: cursor,
        selection: Keyword.get(opts, :selection)
    }
  end

  test "takes four leading spaces off the caret's line, and the caret moves with its text" do
    state = at("first\n    YZ\nlast", {2, 7})

    assert {:event, {:text_changed, :body, "first\nYZ\nlast"}, new_state} = shift_tab(state)
    assert new_state.cursor == {2, 3}
  end

  test "takes at most tab_width spaces, and fewer when the line has fewer" do
    assert {:event, {:text_changed, :body, "  six"}, _} = shift_tab(at("      six", {1, 1}))
    assert {:event, {:text_changed, :body, "two"}, s} = shift_tab(at("  two", {1, 4}))
    assert s.cursor == {1, 2}
  end

  test "takes one leading tab" do
    assert {:event, {:text_changed, :body, "\tx"}, _} = shift_tab(at("\t\tx", {1, 3}))
  end

  test "a caret inside the removed indentation goes to the line's start" do
    assert {:event, {:text_changed, :body, "ab"}, s} = shift_tab(at("    ab", {1, 3}))
    assert s.cursor == {1, 1}
  end

  test "a line with no indentation is left alone and nothing changes" do
    state = at("plain\n    other", {1, 3})

    assert {:noop, ^state} = shift_tab(state)
  end

  test "with a selection, every line it touches loses one unit; one at col 1 of the last line is not touched" do
    state = at("    a\n  b\nc\n    d", {4, 1}, selection: {{1, 3}, {4, 1}})

    assert {:event, {:text_changed, :body, "a\nb\nc\n    d"}, s} = shift_tab(state)
    assert s.selection == {{1, 1}, {4, 1}}
    assert s.cursor == {4, 1}
  end

  test "one Ctrl+Z puts the indentation back" do
    {:event, _, s} = shift_tab(at("    YZ", {1, 7}))
    s = %{s | undo_keys: true}

    assert {:event, {:text_changed, :body, "    YZ"}, _} =
             Reducer.process_input(s, {:key, {:key_z, 1, [:ctrl]}})
  end

  test "Ctrl+Z after Shift+Tab over a selection puts the selection back with the text, so the next key replaces what the user selected (F-504)" do
    text = "    alpha\n    beta"
    state = %{at(text, {2, 9}, selection: {{1, 1}, {2, 9}}) | undo_keys: true}
    ctrl_z = {:key, {:key_z, 1, [:ctrl]}}

    {:event, {:text_changed, :body, "alpha\nbeta"}, s} = shift_tab(state)
    assert s.selection == {{1, 1}, {2, 5}}

    assert {:event, {:text_changed, :body, ^text}, undone} = Reducer.process_input(s, ctrl_z)
    assert undone.selection == {{1, 1}, {2, 9}}
    assert undone.cursor == {2, 9}

    assert {:event, {:text_changed, :body, "Q"}, _} =
             Reducer.process_input(%{undone | focus_time: nil}, {:codepoint, {"Q", []}})

    assert {:event, {:text_changed, :body, "alpha\nbeta"}, redone} =
             Reducer.process_input(undone, {:key, {:key_z, 1, [:ctrl, :shift]}})

    assert redone.selection == {{1, 1}, {2, 5}}
  end

  test "a one-line field still hands Shift+Tab to its host" do
    state = at("    x", {1, 5}, mode: :single_line)

    assert {:event, {:tab_pressed, :body, true}, ^state} = shift_tab(state)
  end

  # A host that walks its fields with Shift+Tab (TodoMe's Description) turns
  # the unindent off: the field leaves its text, caret and selection alone and
  # the key is the host's (Merlinex M-613, F-509).
  test "with shift_tab_unindents: false the key changes nothing in the field" do
    state = at("    alpha\n    beta", {1, 1}, selection: {{1, 1}, {2, 9}}, shift_tab_unindents: false)

    refute match?({:event, _, _}, shift_tab(state))
    {_, after_key} = shift_tab(state)
    assert State.get_text(after_key) == "    alpha\n    beta"
    assert after_key.cursor == {1, 1}
    assert after_key.selection == {{1, 1}, {2, 9}}
  end

  test "the default still unindents" do
    assert at("x", {1, 1}).shift_tab_unindents == true
  end
end
