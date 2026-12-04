defmodule ScenicWidgets.TextField.PageKeysTest do
  # PageDown / PageUp did nothing in a field: no clause matched them, so in a
  # long body the caret could only reach the middle one row at a time, and
  # Shift+PageDown selected nothing (Merlinex M-590, F-488). Now they move the
  # caret a visible page (the frame's rows less one) and Shift extends the
  # selection, as in Quillex and a browser textarea.
  use ExUnit.Case, async: true

  alias ScenicWidgets.TextField.{Reducer, State}

  # 120 px of 16 px rows: 7 rows shown, so a page is 6 rows.
  @page 6

  defp key(state, name, mods) do
    {_, new_state} = Reducer.process_input(state, {:key, {name, 1, mods}})
    new_state
  end

  defp lines(n), do: Enum.map_join(1..n, "\n", &"line #{&1}")

  defp at(text, cursor, mode \\ :multi_line) do
    %{
      State.new(%{
        id: :body,
        mode: mode,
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
      | cursor: cursor
    }
  end

  test "PageDown moves the caret a page down, keeping its column, and scrolls it into view" do
    state = key(at(lines(120), {1, 3}), :key_pagedown, [])

    assert state.cursor == {1 + @page, 3}
    assert state.selection == nil

    state = key(state, :key_pagedown, [])
    assert state.cursor == {1 + 2 * @page, 3}
    assert state.scroll.offset_y > 0
  end

  test "PageUp moves the caret a page up" do
    assert key(at(lines(120), {60, 4}), :key_pageup, []).cursor == {60 - @page, 4}
  end

  test "near the end PageDown stops on the last line; on it, it goes to the end of the text" do
    state = key(at(lines(10), {8, 2}), :key_pagedown, [])
    assert state.cursor == {10, 2}

    assert key(state, :key_pagedown, []).cursor == {10, String.length("line 10") + 1}
  end

  test "on the first line PageUp goes to the start of the text" do
    assert key(at(lines(10), {1, 4}), :key_pageup, []).cursor == {1, 1}
  end

  test "Shift+PageDown selects a page from the caret, and again extends it" do
    state = key(at(lines(120), {2, 1}), :key_pagedown, [:shift])

    assert state.cursor == {2 + @page, 1}
    assert state.selection == {{2, 1}, {2 + @page, 1}}

    state = key(state, :key_pagedown, [:shift])
    assert state.selection == {{2, 1}, {2 + 2 * @page, 1}}
  end

  test "Shift+PageUp selects a page up from the caret" do
    state = key(at(lines(120), {30, 1}), :key_pageup, [:shift])
    assert state.selection == {{30, 1}, {30 - @page, 1}}
  end

  test "a plain PageDown drops a selection" do
    state = %{at(lines(120), {2, 1}) | selection: {{1, 1}, {2, 1}}}
    assert key(state, :key_pagedown, []).selection == nil
  end

  test "a one-line field leaves the page keys alone" do
    state = at("one line", {1, 4}, :single_line)

    assert key(state, :key_pagedown, []) == state
    assert key(state, :key_pageup, [:shift]) == state
  end
end
