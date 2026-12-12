defmodule ScenicWidgets.TextField.InsertAtTest do
  @moduledoc """
  `{:insert_at, pos, text}` (Merlinex M-720): letters a host kept for a
  field that was still starting go in where that typing began, ahead of any
  letters the field took itself meanwhile, in one step.
  """
  use ExUnit.Case, async: true

  alias ScenicWidgets.TextField.{Reducer, State}

  @font_path Path.expand("../../assets/fonts/IBMPlexMono-Regular.ttf", __DIR__)

  defp field(text, opts \\ %{}) do
    State.new(
      Map.merge(
        %{
          id: :field,
          frame: Widgex.Frame.new(%{pin: {0, 0}, size: {400, 200}}),
          initial_text: text,
          mode: :single_line,
          input_mode: :direct,
          focused: true,
          font: %{name: :ibm_plex_mono, size: 16, path: @font_path}
        },
        opts
      )
    )
    |> Map.put(:focus_time, nil)
  end

  defp insert_at(state, pos, text) do
    {:event, {:text_changed, :field, new_text}, new_state} =
      Reducer.process_action(state, {:insert_at, pos, text})

    {new_text, new_state}
  end

  test "with the starting selection untouched, the text replaces it" do
    state = field("New TidBit", %{initial_selection: :all})
    assert state.selection == {{1, 1}, {1, 11}}

    {text, state} = insert_at(state, {1, 1}, "Run3")

    assert text == "Run3"
    assert state.selection == nil
    assert state.cursor == {1, 5}
  end

  test "letters the field took itself stay after the inserted text, and the caret stays after them" do
    # " at" was typed over the selection before the kept "Run3" arrived.
    state = %{field(" at") | cursor: {1, 4}, selection: nil}

    {text, state} = insert_at(state, {1, 1}, "Run3")

    assert text == "Run3 at"
    assert state.cursor == {1, 8}

  end

  test "a selection after the point moves right with the text" do
    state = %{field("abcd") | cursor: {1, 5}, selection: {{1, 3}, {1, 5}}}

    {text, state} = insert_at(state, {1, 2}, "XY")

    assert text == "aXYbcd"
    assert state.selection == {{1, 5}, {1, 7}}
    assert state.cursor == {1, 7}
  end

  test "nothing to insert changes nothing" do
    state = %{field("abc") | cursor: {1, 4}}
    assert {:noop, ^state} = Reducer.process_action(state, {:insert_at, {1, 1}, ""})
  end

  test "typing after it continues at the caret" do
    state = %{field(" at") | cursor: {1, 4}, selection: nil}
    {_text, state} = insert_at(state, {1, 1}, "Run3")

    {:event, {:text_changed, :field, text}, _state} = Reducer.process_action(state, {:insert_text, " once"})
    assert text == "Run3 at once"
  end
end
