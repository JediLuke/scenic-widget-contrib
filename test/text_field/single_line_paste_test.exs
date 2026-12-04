defmodule ScenicWidgets.TextField.SingleLinePasteTest do
  @moduledoc """
  A paste into a `:single_line` field stays on one line (Merlinex M-121,
  F-080): its line breaks and tabs become spaces, and the line breaks a
  copied line carries at either end are dropped. A `:multi_line` field keeps
  the paste as it is.
  """
  use ExUnit.Case, async: true

  alias ScenicWidgets.TextField.{Reducer, State}

  @font_path Path.expand("../../assets/fonts/IBMPlexMono-Regular.ttf", __DIR__)

  defp field(text, mode) do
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

    %{state | cursor: {1, String.length(text) + 1}, focus_time: nil}
  end

  defp paste(state, text) do
    {:event, {:text_changed, :field, new_text}, new_state} =
      Reducer.process_action(state, {:insert_text, text})

    {new_text, new_state}
  end

  test "a single-line field turns pasted line breaks and tabs into spaces" do
    {text, state} = paste(field("", :single_line), "First line\nSecond line\r\nThird\ttabbed")

    assert text == "First line Second line Third tabbed"
    assert state.lines == ["First line Second line Third tabbed"]
    assert state.cursor == {1, String.length(text) + 1}
  end

  test "a single-line field drops the line breaks a copied line carries at its ends" do
    {text, _state} = paste(field("Tag: ", :single_line), "\nbooks\r\n")

    assert text == "Tag: books"
  end

  test "a single-line paste in the middle of the text keeps the text either side" do
    state = %{field("ab", :single_line) | cursor: {1, 2}}
    {text, state} = paste(state, "x\ny")

    assert text == "ax yb"
    assert state.cursor == {1, 5}
  end

  test "a multi-line field keeps the paste's lines" do
    {text, state} = paste(field("", :multi_line), "First line\nSecond line")

    assert text == "First line\nSecond line"
    assert state.lines == ["First line", "Second line"]
  end
  test "a multi-line field turns pasted Windows and old Mac line ends into its own (M-622)" do
    {text, state} = paste(field("", :multi_line), "alpha\r\nbeta\r\ngamma\rdelta\r\n")

    assert text == "alpha\nbeta\ngamma\ndelta\n"
    assert state.lines == ["alpha", "beta", "gamma", "delta", ""]
    assert state.cursor == {5, 1}
  end

  test "a multi-line paste of CRLF lines leaves End right after each line's last letter (M-622)" do
    {_text, state} = paste(field("", :multi_line), "alpha\r\nbeta\r\ngamma")

    assert Enum.at(state.lines, 1) == "beta"
    refute Enum.any?(state.lines, &String.contains?(&1, "\r"))
  end

  test "a paste of only line breaks changes nothing and pushes no undo step (M-439)" do
    {_text, state} = paste(field("Alpha", :single_line), " one\ntwo ")
    assert State.get_text(state) == "Alpha one two "

    assert {:noop, ^state} = Reducer.process_action(state, {:insert_text, "\n\n"})

    {:ok, undone} = State.undo(state)
    assert State.get_text(undone) == "Alpha"
  end

  test "a paste of only line breaks over a selection still deletes the selection" do
    state = %{field("Alpha", :single_line) | selection: {{1, 1}, {1, 6}}, cursor: {1, 6}}
    {text, _state} = paste(state, "\r\n")

    assert text == ""
  end
end
