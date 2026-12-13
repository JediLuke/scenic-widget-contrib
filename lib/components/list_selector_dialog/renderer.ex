defmodule ScenicWidgets.ListSelectorDialog.Renderer do
  @moduledoc """
  Rendering functions for ListSelectorDialog component.

  Handles all visual rendering including the modal backdrop, dialog box,
  scrollable list of items, and action buttons.
  """

  import Scenic.Primitives

  alias ScenicWidgets.ListSelectorDialog.State
  alias ScenicWidgets.MenuBar.TextHelper

  @tick_box_size 14
  @tick_box_width 24

  @doc """
  Renders the complete dialog graph.
  """
  def render(%State{} = state) do
    Scenic.Graph.build()
    |> render_backdrop(state)
    |> render_dialog(state)
  end

  # Renders the semi-transparent modal backdrop
  defp render_backdrop(graph, %State{frame: frame, theme: theme}) do
    {vp_width, vp_height} = get_size(frame)
    graph |> rect({vp_width, vp_height}, fill: theme.backdrop)
  end

  # Renders the main dialog box with all contents
  defp render_dialog(graph, %State{} = state) do
    %{dialog_x: dx, dialog_y: dy, dimensions: dims, theme: theme} = state

    graph
    |> group(fn g ->
      g
      # Dialog background
      |> rrect({dims.dialog_width, dims.dialog_height, 8},
          fill: theme.dialog_bg,
          stroke: {2, theme.dialog_border})
      # Title
      |> text(state.title,
          translate: {20, 35},
          fill: theme.title,
          font_size: 20)
      # Subtitle
      |> text(state.subtitle,
          translate: {20, 60},
          fill: theme.subtitle,
          font_size: 12)
      # List area background
      |> rect({dims.dialog_width - 40, dims.list_height},
          fill: theme.list_bg,
          translate: {20, 75})
      # Clipped list content
      |> group(fn list_g ->
        list_g
        |> render_items(state)
        |> render_empty_label(state)
      end,
        scissor: {dims.dialog_width - 40, dims.list_height},
        translate: {20, 75})
      # Scrollbar (outside scissor)
      |> render_scrollbar(state)
      # Buttons
      |> render_buttons(state)
    end,
    translate: {dx, dy})
  end

  # Renders list items inside the scissor-clipped group
  defp render_items(graph, %State{} = state) do
    %{items: items, dimensions: dims, theme: theme, scroll_offset: scroll_offset} = state
    item_w = State.item_width(dims)

    names = row_names(state, dims.list_padding + item_w - 10 - name_x(state, dims))

    items
    |> Enum.with_index()
    |> Enum.reduce(graph, fn {item, idx}, g ->
      item_y = dims.list_padding + idx * dims.item_height - scroll_offset

      # Only render if potentially visible
      if item_y > -dims.item_height and item_y < dims.list_height do
        bg_color = cond do
          idx == state.selected_index -> theme.item_selected
          idx == state.hover_index -> theme.item_hover
          true -> theme.item_bg
        end

        description = State.item_description(state, item)

        text_x = name_x(state, dims)
        room = dims.list_padding + item_w - 10 - text_x

        g
        |> rrect({item_w, dims.item_height - 5, 4},
            fill: bg_color,
            translate: {dims.list_padding, item_y})
        |> render_tick_box(state, item, item_y)
        |> text(Enum.at(names, idx),
            id: {:list_selector_item_name, idx},
            translate: {text_x, item_y + 22},
            fill: theme.item_text,
            font_size: 14)
        |> text(cut_to(description, room, 11, :end),
            id: {:list_selector_item_description, idx},
            translate: {text_x, item_y + 40},
            fill: description_fill(theme, idx == state.selected_index),
            font_size: 11)
      else
        g
      end
    end)
  end

  defp name_x(%State{checkable: true}, dims), do: dims.list_padding + 10 + @tick_box_width
  defp name_x(%State{checkable: false}, dims), do: dims.list_padding + 10

  # Every row's name as drawn. Under `cut: :middle`, rows whose middle cuts
  # come out alike though their names differ (alike at both ends, parting in
  # the middle) are each cut around the first letter where it parts from the
  # nearest look-alike, so the user can tell them apart (Merlinex M-702 item
  # 6, F-619). Each name is measured once, whether drawn or not, so a row
  # reads the same however far the list is scrolled.
  defp row_names(%State{items: items} = state, room) do
    names = Enum.map(items, &State.item_name(state, &1))
    cuts = Enum.map(names, &cut_to(&1, room, 14, state.cut))

    case state.cut do
      :end -> cuts
      :middle -> keep_differences(names, cuts, room)
    end
  end

  defp keep_differences(names, cuts, room) do
    alike =
      Enum.zip(names, cuts)
      |> Enum.group_by(fn {_name, cut} -> cut end, fn {name, _cut} -> name end)

    Enum.zip_with(names, cuts, fn name, cut ->
      case Enum.uniq(alike[cut]) -- [name] do
        [] ->
          cut

        twins ->
          at = twins |> Enum.map(&shared_start(name, &1)) |> Enum.max()
          {_, around} = TextHelper.truncate_around(name, room, at, font: :roboto, font_size: 14)
          around
      end
    end)
  end

  # How many graphemes two names share from their start
  defp shared_start(a, b) do
    Enum.zip(String.graphemes(a), String.graphemes(b))
    |> Enum.take_while(fn {x, y} -> x == y end)
    |> length()
  end

  # A name or description wider than its row is cut with the menu bar's
  # ellipsis and measure, as SideNav cuts its rows, so it neither runs past the
  # row's fill nor over the scrollbar (Merlinex M-237)
  # A host's `cut: :middle` keeps both ends of a name (Merlinex M-702 item 4)
  defp cut_to(text, width, font_size, :end) do
    case TextHelper.truncate_text(text, width, font: :roboto, font_size: font_size) do
      {:ok, text} -> text
      {:truncated, text} -> text
    end
  end

  defp cut_to(text, width, font_size, :middle) do
    case TextHelper.truncate_middle(text, width, font: :roboto, font_size: font_size) do
      {:ok, text} -> text
      {:truncated, text} -> text
    end
  end

  # The selected row's description is drawn on the selection fill, where the
  # muted grey of the other rows can hardly be read (Merlinex M-246)
  defp description_fill(theme, true = _selected?), do: theme.item_description_selected
  defp description_fill(theme, false), do: theme.item_description

  # A host's line saying why the box is empty, drawn where the first row would be
  defp render_empty_label(graph, %State{items: [], empty_label: label} = state) when is_binary(label) do
    %{dimensions: dims, theme: theme} = state

    text(graph, label,
      id: :list_selector_empty_label,
      translate: {dims.list_padding + 10, dims.list_padding + 22},
      fill: theme.item_description,
      font_size: 14)
  end

  defp render_empty_label(graph, _state), do: graph

  # A checkable row's tick box, left of its name; a tick inside when checked
  defp render_tick_box(graph, %State{checkable: false}, _item, _item_y), do: graph

  defp render_tick_box(graph, %State{dimensions: dims, theme: theme} = state, item, item_y) do
    box_x = dims.list_padding + 10
    box_y = item_y + (dims.item_height - 5 - @tick_box_size) / 2

    graph =
      rrect(graph, {@tick_box_size, @tick_box_size, 3},
        id: :list_selector_tick_box,
        stroke: {1, theme.item_text},
        translate: {box_x, box_y})

    if State.checked?(state, item) do
      path(graph,
        [:begin, {:move_to, 3, 7}, {:line_to, 6, 11}, {:line_to, 11, 3}],
        id: :list_selector_tick,
        stroke: {2, theme.item_text},
        translate: {box_x, box_y})
    else
      graph
    end
  end

  # Renders the scrollbar if content overflows (geometry from State.scrollbar/1,
  # which the press and drag hit-tests share)
  defp render_scrollbar(graph, %State{} = state) do
    %{theme: theme} = state

    case State.scrollbar(state) do
      nil ->
        graph

      bar ->
        graph
        |> rrect({bar.width, bar.track_h, 3},
            fill: theme.scrollbar_track,
            translate: {bar.x, bar.track_y})
        |> rrect({bar.width, bar.thumb_h, 3},
            fill: theme.scrollbar_thumb,
            translate: {bar.x, bar.thumb_y})
    end
  end

  # Renders the Cancel and Confirm buttons
  defp render_buttons(graph, %State{} = state) do
    %{dimensions: dims, theme: theme} = state

    confirm_color = if State.confirm_enabled?(state) do
      theme.button_confirm
    else
      theme.button_confirm_disabled
    end

    {cancel_x, cancel_y, btn_w, btn_h} = State.cancel_button_bounds(state)
    {confirm_x, confirm_y, _, _} = State.confirm_button_bounds(state)

    graph
    |> render_cancel_button(state, {cancel_x, cancel_y, btn_w, btn_h})
    # Confirm button
    |> rrect({btn_w, btn_h, 4},
        fill: confirm_color,
        translate: {confirm_x, confirm_y})
    |> text(state.confirm_label,
        translate: {confirm_x + 20, confirm_y + 22},
        fill: theme.button_text,
        font_size: 14)
  end

  # `cancel_label: false`: no Cancel button (Merlinex M-653)
  defp render_cancel_button(graph, %State{cancel_label: false}, _bounds), do: graph

  defp render_cancel_button(graph, %State{theme: theme} = state, {cancel_x, cancel_y, btn_w, btn_h}) do
    graph
    |> rrect({btn_w, btn_h, 4},
        fill: theme.button_cancel,
        translate: {cancel_x, cancel_y})
    |> text(state.cancel_label,
        translate: {cancel_x + 15, cancel_y + 22},
        fill: theme.button_text,
        font_size: 14)
  end

  # Helper to get viewport size from frame
  defp get_size(%{size: %{width: w, height: h}}), do: {w, h}
  defp get_size(%{size: {w, h}}), do: {w, h}
  defp get_size(frame) when is_map(frame) do
    case frame[:size] do
      {w, h} -> {w, h}
      %{width: w, height: h} -> {w, h}
      _ -> {800, 600}
    end
  end
end
