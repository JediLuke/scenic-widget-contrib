defmodule ScenicWidgets.RowPane.Reducer do
  @moduledoc """
  What the keys and the mouse do to a `ScenicWidgets.RowPane`: each function
  takes the state and returns `{state, events}`, the events being what follows
  `:row_pane` in the tuples the parent gets.

  Rows open and shut, are ticked and are filtered by the host: here that is
  only reported, and shows when the host sends the rows again.
  """

  alias ScenicWidgets.RowPane.{Settings, State}
  alias Widgex.Scroll.ScrollReducer

  @doc "A plain key, with the keys on the rows. Any other key does nothing."
  def key(%State{} = state, :key_down), do: {move(state, 1), []}
  def key(%State{} = state, :key_up), do: {move(state, -1), []}
  def key(%State{} = state, :key_pagedown), do: {move(state, page(state)), []}
  def key(%State{} = state, :key_pageup), do: {move(state, -page(state)), []}
  def key(%State{rows: {}} = state, key) when key in [:key_home, :key_end], do: {state, []}
  def key(%State{} = state, :key_home), do: {State.put_cursor(state, 0), []}

  def key(%State{} = state, :key_end),
    do: {State.put_cursor(state, State.row_count(state) - 1), []}

  def key(%State{settings_open?: true} = state, :key_esc), do: Settings.open(state, false)
  def key(%State{} = state, :key_esc), do: {state, [{:escape}]}
  def key(%State{cursor: nil} = state, _key), do: {state, []}

  def key(%State{} = state, key) when key in [:key_enter, :key_kpenter],
    do: {state, open(State.cursor_row(state))}

  def key(%State{} = state, :key_space) do
    case State.cursor_row(state) do
      %{kind: :leaf, id: id} -> {state, [{:preview, id}]}
      %{kind: kind, id: id} when kind in [:branch, :section] -> {state, [{:toggle, id}]}
      %{kind: :note} -> {state, []}
    end
  end

  # Right opens a branch, then goes into it; Left shuts it, then goes out.
  def key(%State{cursor: i} = state, :key_right) do
    case State.cursor_row(state) do
      %{kind: kind, expanded?: false, id: id} when kind in [:branch, :section] ->
        {state, [{:toggle, id}]}

      %{kind: :section} ->
        {move(state, 1), []}

      %{kind: :branch, depth: depth} ->
        if i + 1 < State.row_count(state) and State.row_at(state, i + 1).depth > depth,
          do: {State.put_cursor(state, i + 1), []},
          else: {state, []}

      _leaf_or_note ->
        {state, []}
    end
  end

  def key(%State{cursor: i} = state, :key_left) do
    case State.cursor_row(state) do
      %{kind: kind, expanded?: true, id: id} when kind in [:branch, :section] ->
        {state, [{:toggle, id}]}

      %{kind: :section} ->
        {state, []}

      %{depth: depth} ->
        case Enum.find((i - 1)..0//-1, &out?(State.row_at(state, &1), depth)) do
          nil -> {state, []}
          parent -> {State.put_cursor(state, parent), []}
        end
    end
  end

  def key(%State{} = state, _key), do: {state, []}

  # A bar is what the rows of its part are in, those that are in nothing else.
  defp out?(%{kind: :section}, _depth), do: true
  defp out?(row, depth), do: row.depth < depth

  @doc """
  A key with the modifiers of an action's: the cursor row's tick box, if it is
  the box's key, or else the row's action that has it.
  """
  def action_key(%State{cursor: nil} = state, _key), do: {state, []}

  def action_key(%State{check_key: key} = state, key) when key != nil do
    row = State.cursor_row(state)
    {state, if(row.check == nil, do: [], else: row_event(row, :check))}
  end

  def action_key(%State{} = state, key) do
    row = State.cursor_row(state)
    {state, for(%{key: ^key, id: id} <- row.actions, do: {:action, row.id, id})}
  end

  defp move(%State{rows: {}} = state, _by), do: state
  # The first press shows where the cursor is.
  defp move(%State{cursor: nil} = state, _by), do: State.put_cursor(state, 0)

  defp move(%State{cursor: i} = state, by),
    do: State.put_cursor(state, i |> Kernel.+(by) |> max(0) |> min(State.row_count(state) - 1))

  # A page keeps one row in sight.
  defp page(state),
    do: max(trunc(State.body_frame(state).size.height / State.row_height(state)) - 1, 1)

  defp open(%{kind: kind, id: id}) when kind in [:branch, :section], do: [{:toggle, id}]
  defp open(%{kind: :leaf, id: id}), do: [{:activate, id}]
  defp open(%{kind: :note}), do: []

  @doc "A press on whatever `State.hit_test/2` found, the filter field excepted."
  def click(%State{} = state, nil), do: {state, []}
  def click(%State{} = state, :close), do: {state, [{:close}]}
  def click(%State{} = state, :gear), do: Settings.open(state, not state.settings_open?)
  def click(%State{} = state, {:header, id}), do: {state, [{:header, id}]}

  def click(%State{} = state, {:row, index, part}) do
    row = State.row_at(state, index)
    # Not scrolled to: a half-visible row would move from under the pointer.
    {%{state | cursor: index, keys: :rows}, row_event(row, part)}
  end

  defp row_event(row, nil), do: open(row)
  defp row_event(row, :toggle), do: [{:toggle, row.id}]
  defp row_event(row, :check), do: [{:check, row.id, row.check != true}]
  defp row_event(row, {:action, action_id}), do: [{:action, row.id, action_id}]

  @doc "The pointer moved."
  def hover(%State{} = state, point) do
    hovered =
      case State.hit_test(state, point) do
        # Where on it does not matter, and would be another place at every move.
        part when part == :panel or elem(part, 0) == :bar -> nil
        part -> part
      end

    %{state | hovered: hovered}
  end

  @doc "The wheel, over the pane. The row that slides under the pointer lights."
  def wheel(%State{} = state, dy, point) do
    # Turned down means the content moves up.
    hover(%{state | scroll: ScrollReducer.handle_wheel(state.scroll, -dy)}, point)
  end

  @doc "The filter's text changed: the matches are read from the top."
  def filter(%State{filter_text: text} = state, text), do: {state, []}

  def filter(%State{} = state, text) do
    scroll = ScrollReducer.scroll_to_top(state.scroll)
    {%{state | filter_text: text, scroll: scroll, cursor: nil}, [{:filter_changed, text}]}
  end
end
