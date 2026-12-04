defmodule ScenicWidgets.TextField.PasteScrollContentTest do
  @moduledoc """
  A long paste into a short multi-line field (Merlinex M-588, F-486): the
  field learns the pasted text's height at once, so the caret it scrolled to
  stays in view when the host then grows the field. The paste used to leave
  the content one line tall: the host's next frame clamped the scroll to 0,
  and the field showed the paste's top with the caret below it.
  """
  use ExUnit.Case, async: true

  alias ScenicWidgets.TextField.{Reducer, State}

  @font_path Path.expand("../../assets/fonts/IBMPlexMono-Regular.ttf", __DIR__)

  defp field(height) do
    State.new(%{
      id: :body,
      frame: Widgex.Frame.new(%{pin: {0, 0}, size: {600, height}}),
      initial_text: "",
      mode: :multi_line,
      input_mode: :direct,
      focused: true,
      font: %{name: :ibm_plex_mono, size: 16, path: @font_path}
    })
  end

  defp caret_in_view?(%State{cursor: {line, _}} = state) do
    lh = State.line_height(state)
    top = (line - 1) * lh
    top >= state.scroll.offset_y and top + lh <= state.scroll.offset_y + state.frame.size.height
  end

  @paste Enum.map_join(1..120, "\n", &"row #{&1}")

  test "a paste counts the pasted rows in the field's content height" do
    state = field(77)

    assert {:event, {:text_changed, :body, @paste}, pasted} =
             Reducer.process_action(state, {:insert_text, @paste})

    assert pasted.cursor == {120, 8}
    assert pasted.scroll.content_height >= 120 * State.line_height(pasted)
    assert caret_in_view?(pasted)
  end

  test "the caret stays in view when the host then grows the field" do
    {:event, _, pasted} = Reducer.process_action(field(77), {:insert_text, @paste})

    # What handle_update's relayout does with the host's taller frame.
    grown =
      %{pasted | frame: Widgex.Frame.new(%{pin: {0, 0}, size: {600, 1114}})}
      |> State.recalculate_scroll_viewport()
      |> Reducer.update_scroll_content_size()

    assert grown.scroll.offset_y > 0
    assert caret_in_view?(grown)
  end
end
