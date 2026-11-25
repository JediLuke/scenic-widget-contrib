defmodule ScenicWidgets.TextField.ReplaceTextTest do
  # A host's `put_child(id, text)` replaces the whole text. The scroll's
  # content size must follow it: TodoMe puts a long description draft back
  # into a field rebuilt with the shorter stored text (T-177 part 4c), and
  # with the old size the field drew no scrollbar and its wheel stopped at
  # the stored text's foot until the next key.
  use ExUnit.Case, async: true

  alias ScenicWidgets.TextField.{Reducer, State}

  @long Enum.map_join(1..35, "\n", &"line #{String.pad_leading("#{&1}", 2, "0")}")

  test "the content height covers every line put" do
    state = Reducer.replace_text(built_with("no priority"), @long)

    assert state.scroll.content_height >= 35 * State.line_height(state)
  end

  test "the caret goes after the last character" do
    state = Reducer.replace_text(built_with("no priority"), @long)

    assert state.cursor == {35, String.length("line 35") + 1}
    assert state.lines |> length() == 35
  end

  test "the wheel scrolls down past the text the field was built with" do
    state = Reducer.replace_text(built_with("no priority"), @long)

    assert offset_y(wheel_down(state, 5)) > 0
  end

  test "a shorter text put shrinks the content back" do
    long = Reducer.replace_text(built_with(""), @long)
    short = Reducer.replace_text(long, "one line")

    assert short.scroll.content_height < long.scroll.content_height
    assert short.scroll.content_height <= short.scroll.viewport_height
  end

  test "setting the lines alone is what left the wheel stuck" do
    built = built_with("no priority")
    stale = %{built | lines: String.split(@long, "\n")}

    assert offset_y(wheel_down(stale, 5)) == 0
  end

  # F-085 (M-132): a put that clears the field kept the old text's selection,
  # so the next Ctrl+C in the empty box copied "" over the clipboard.
  test "a put drops the old text's selection" do
    {:noop, selected} = Reducer.process_input(built_with("garden shed"), {:key, {:key_a, 1, [:ctrl]}})
    assert selected.selection != nil

    cleared = Reducer.replace_text(selected, "")

    assert cleared.selection == nil
    assert {:noop, _} = Reducer.process_input(cleared, {:key, {:key_c, 1, [:ctrl]}})
  end

  test "a put that changes the line count drops folds, as an edit does" do
    folded = %{built_with("a\n  b\n  c") | folds: MapSet.new([1])}

    assert Reducer.replace_text(folded, "one line").folds == MapSet.new()
  end

  defp built_with(text) do
    State.new(%{
      id: :description,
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

  defp wheel_down(state, notches) do
    {_, state} = Reducer.process_input(state, {:cursor_scroll, {{0, -notches}, {10, 10}}})
    state
  end

  defp offset_y(state), do: state.scroll.offset_y
end
