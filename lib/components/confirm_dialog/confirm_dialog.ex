defmodule ScenicWidgets.ConfirmDialog do
  @moduledoc """
  A modal confirmation dialog component for Scenic.

  Renders a centred dialog with a title, message, and a row of action buttons.
  Each button fires a `{:confirm_dialog_response, id, action}` event to the
  parent scene when clicked. From the keyboard:

  - `Enter` (main or keypad) — fires the `:default` button, if one is given
    (no Ctrl, Alt, Meta or Shift held). The default is drawn with a ring.
    Give the SAFE choice as the default: `:cancel` on anything destructive.
  - `Escape` — equivalent to `:cancel`

  No letter key answers a dialog: keys typed straight after the dialog opens
  (type-ahead) must never take a choice.

  ## Usage

      graph
      |> ScenicWidgets.ConfirmDialog.add_to_graph(
        %{
          frame:   scene_frame,
          title:   "Unsaved Changes",
          message: "Save changes to \\"my_file.txt\\" before closing?",
          buttons: [{:save, "Save"}, {:discard, "Discard"}, {:cancel, "Cancel"}],
          default: :save
        },
        id: :unsaved_prompt
      )

  ## Events

  `{:confirm_dialog_response, id, action}` — where `action` is one of the
  atoms given in the `:buttons` list (e.g. `:save`, `:discard`, `:cancel`).

  ## Layout constants

  - Dialog width: 420px
  - Button width: 100px, height: 32px, spacing: 16px
  - Dialog is centred in the viewport
  """

  use Scenic.Component, has_children: false
  require Logger

  import Scenic.Primitives

  alias Scenic.Graph

  # ─────────────────────────────────────────────────
  # Layout constants
  # ─────────────────────────────────────────────────

  @dialog_width 420
  @dialog_height 220
  @button_min_width 100
  @button_max_width 160
  @button_height 32
  @button_spacing 16
  # y inside the dialog box where the button row starts
  @button_y_offset 140

  # ─────────────────────────────────────────────────
  # Validation
  # ─────────────────────────────────────────────────

  @doc """
  Validate ConfirmDialog initialisation data.

  Expects a map with:
  - `:frame`   — a map (viewport/scene frame; used to centre the dialog)
  - `:title`   — binary title string
  - `:message` — binary body string
  - `:buttons` — non-empty list of `{atom, binary}` tuples
  - `:default` — optional; the action Enter fires, one of the buttons'

  Extra keys are passed through unchanged.
  """
  @impl Scenic.Component
  def validate(%{frame: frame, title: title, message: message, buttons: buttons} = data)
      when is_map(frame) and is_binary(title) and is_binary(message) do
    with :ok <- validate_buttons(buttons),
         :ok <- validate_default(data) do
      {:ok, data}
    end
  end

  def validate(%{frame: frame} = _data) when not is_map(frame) do
    {:error, "ConfirmDialog :frame must be a map, got: #{inspect(frame)}"}
  end

  def validate(%{title: title} = _data) when not is_binary(title) do
    {:error, "ConfirmDialog :title must be a binary string, got: #{inspect(title)}"}
  end

  def validate(%{message: msg} = _data) when not is_binary(msg) do
    {:error, "ConfirmDialog :message must be a binary string, got: #{inspect(msg)}"}
  end

  def validate(data) do
    missing =
      [:frame, :title, :message, :buttons]
      |> Enum.reject(&Map.has_key?(data, &1))

    {:error, "ConfirmDialog missing required keys: #{inspect(missing)}"}
  end

  defp validate_buttons([]), do: {:error, "ConfirmDialog :buttons must be a non-empty list"}

  defp validate_buttons(buttons) when is_list(buttons) do
    Enum.reduce_while(buttons, :ok, fn
      {action, label}, :ok when is_atom(action) and is_binary(label) ->
        {:cont, :ok}

      {action, _label}, :ok when not is_atom(action) ->
        {:halt, {:error, "ConfirmDialog button action must be an atom, got: #{inspect(action)}"}}

      {_action, label}, :ok when not is_binary(label) ->
        {:halt, {:error, "ConfirmDialog button label must be a string, got: #{inspect(label)}"}}

      _other, :ok ->
        {:halt, {:error, "ConfirmDialog each button must be a 2-tuple {atom, binary}"}}
    end)
  end

  defp validate_buttons(_), do: {:error, "ConfirmDialog :buttons must be a list"}

  defp validate_default(%{default: default, buttons: buttons}) do
    if action_present?(buttons, default) do
      :ok
    else
      {:error, "ConfirmDialog :default #{inspect(default)} is not one of the buttons"}
    end
  end

  defp validate_default(_data), do: :ok

  # ─────────────────────────────────────────────────
  # Public helpers (pure, testable without Scenic)
  # ─────────────────────────────────────────────────

  @doc """
  Return the fill colour for a button based on its action atom.

  Colour semantics:
  - `:save`    → green  (positive / primary action)
  - `:discard` → orange (destructive action — caution colour)
  - anything else (`:cancel`, unknown) → grey (neutral)
  """
  def button_color(:save), do: {60, 130, 70}
  def button_color(:discard), do: {170, 100, 30}
  def button_color(_), do: {80, 80, 85}

  @doc """
  Compute layout bounds for a list of buttons.

  Returns a list of `{action, x, y, width, height}` tuples (one per button),
  positioned so the entire row is horizontally centred within `@dialog_width`.

  The `x` and `y` offsets are *relative to the dialog box origin* (not the
  full viewport).
  """
  def button_bounds(buttons) do
    widths = Enum.map(buttons, fn {_action, label} -> button_width(label) end)
    row_width = Enum.sum(widths) + max(length(buttons) - 1, 0) * @button_spacing
    start_x = (@dialog_width - row_width) / 2

    buttons
    |> Enum.zip(widths)
    |> Enum.map_reduce(start_x, fn {{action, _label}, width}, x ->
      {{action, x, @button_y_offset, width, @button_height}, x + width + @button_spacing}
    end)
    |> elem(0)
  end

  defp button_bounds(buttons, dialog_width, y) do
    widths = Enum.map(buttons, fn {_action, label} -> button_width(label) end)
    row_width = Enum.sum(widths) + max(length(buttons) - 1, 0) * @button_spacing

    buttons
    |> Enum.zip(widths)
    |> Enum.map_reduce((dialog_width - row_width) / 2, fn {{action, _label}, width}, x ->
      {{action, x, y, width, @button_height}, x + width + @button_spacing}
    end)
    |> elem(0)
  end

  defp button_width(label) do
    label
    |> String.length()
    |> Kernel.*(8)
    |> Kernel.+(28)
    |> max(@button_min_width)
    |> min(@button_max_width)
  end

  # ─────────────────────────────────────────────────
  # Lifecycle
  # ─────────────────────────────────────────────────

  @impl Scenic.Scene
  def init(scene, data, opts) do
    id = Keyword.get(opts, :id, :confirm_dialog)
    graph = render_graph(data, id)

    scene =
      scene
      |> assign(data: data, id: id)
      |> push_graph(graph)

    # Clicks arrive through the buttons' own `input: :cursor_button`.
    # Requesting :cursor_button as well delivered every click twice.
    request_input(scene, [:key])
    capture_input(scene, [:key, :codepoint])

    {:ok, scene}
  end

  # ─────────────────────────────────────────────────
  # Input handling
  # ─────────────────────────────────────────────────

  @impl Scenic.Scene
  def handle_input({:key, {:key_esc, 1, _mods}}, _ctx, scene) do
    emit_response(scene, :cancel)
  end

  # Enter takes the default button. Caps Lock and Num Lock are not chords.
  def handle_input({:key, {key, 1, mods}}, _ctx, %{assigns: %{data: %{default: default}}} = scene)
      when key in [:key_enter, :key_kpenter] do
    if chord?(mods), do: {:noreply, scene}, else: emit_response(scene, default)
  end

  def handle_input({:cursor_button, {:btn_left, 1, _mods, coords}}, _ctx, scene) do
    data = scene.assigns.data
    layout = layout(data)

    clicked =
      Enum.find(layout.buttons, fn {_action, bx, by, bw, bh} ->
        {cx, cy} = coords
        abs_x = layout.x + bx
        abs_y = layout.y + by
        cx >= abs_x and cx <= abs_x + bw and cy >= abs_y and cy <= abs_y + bh
      end)

    case clicked do
      {action, _, _, _, _} -> emit_response(scene, action)
      nil -> {:noreply, scene}
    end
  end

  def handle_input(_input, _ctx, scene), do: {:noreply, scene}

  defp chord?(mods), do: Enum.any?(mods, &(&1 in [:ctrl, :alt, :meta, :shift]))

  # ─────────────────────────────────────────────────
  # Private rendering
  # ─────────────────────────────────────────────────

  defp render_graph(data, id) do
    layout = layout(data)
    theme = Map.get(data, :theme, %{})

    Graph.build()
    |> ScenicWidgets.ModalShell.overlay(data.frame, :"#{id}_overlay",
      fill: Map.get(theme, :overlay, {0, 0, 0, 160})
    )
    |> ScenicWidgets.ModalShell.panel(layout, :"#{id}_bg",
      fill: Map.get(theme, :panel, {45, 48, 55}),
      stroke: {1, Map.get(theme, :panel_border, {80, 85, 95})}
    )
    # Title
    |> text(data.title,
      translate: {layout.x + 24, layout.y + 38},
      fill: Map.get(theme, :text, :white),
      font_size: 19,
      font_weight: :bold,
      id: :"#{id}_title"
    )
    |> render_message(layout.lines, layout.x, layout.y, theme, id)
    |> render_buttons(data.buttons, layout.buttons, layout.x, layout.y, id, theme)
    |> render_default_ring(data, layout, id, theme)
  end

  # The button Enter fires gets a ring around it, so the keyboard choice is
  # visible before it is taken.
  defp render_default_ring(graph, %{default: default}, layout, id, theme) do
    {_action, bx, by, bw, bh} = List.keyfind(layout.buttons, default, 0)

    rrect(graph, {bw + 6, bh + 6, 6},
      stroke: {2, Map.get(theme, :focus_ring, {235, 235, 240})},
      translate: {layout.x + bx - 3, layout.y + by - 3},
      id: :"#{id}_btn_#{default}_default"
    )
  end

  defp render_default_ring(graph, _data, _layout, _id, _theme), do: graph

  defp render_message(graph, lines, x, y, theme, id) do
    lines
    |> Enum.with_index()
    |> Enum.reduce(graph, fn {line, index}, g ->
      text(g, line,
        translate: {x + 24, y + 78 + index * 20},
        fill: Map.get(theme, :dim_text, {200, 200, 205}),
        font_size: 14,
        id: if(index == 0, do: :"#{id}_msg", else: :"#{id}_msg_#{index}")
      )
    end)
  end

  defp render_buttons(graph, buttons, bounds, dlg_x, dlg_y, id, theme) do
    Enum.zip(buttons, bounds)
    |> Enum.reduce(graph, fn {{_action, label}, {action, bx, by, bw, bh}}, g ->
      color = themed_button_color(action, theme)
      btn_id = :"#{id}_btn_#{action}"

      g
      |> rrect({bw, bh, 4},
        fill: color,
        translate: {dlg_x + bx, dlg_y + by},
        input: :cursor_button,
        id: btn_id
      )
      |> text(label,
        translate: {dlg_x + bx + bw / 2, dlg_y + by + bh - 8},
        fill: label_color(action, theme),
        font_size: 13,
        text_align: :center,
        id: :"#{btn_id}_lbl"
      )
    end)
  end

  @doc """
  The colour of a button's label: `accent_text` on the coloured ones, and on a
  plain one `button_text`, if the theme tells them apart.
  """
  def label_color(action, theme) when action in [:save, :discard],
    do: Map.get(theme, :accent_text, :white)

  def label_color(_action, %{button_text: color}), do: color
  def label_color(_action, theme), do: Map.get(theme, :accent_text, :white)

  defp themed_button_color(:save, theme), do: Map.get(theme, :success, button_color(:save))
  defp themed_button_color(:discard, theme), do: Map.get(theme, :danger, button_color(:discard))
  defp themed_button_color(_action, theme), do: Map.get(theme, :button, button_color(:cancel))

  defp layout(data) do
    {vw, vh} = viewport_size(data.frame)
    width = min(max(@dialog_width, min(vw - 40, 560)), vw - 24)
    lines = wrap_message(data.message, max(trunc((width - 48) / 7.5), 20))
    height = min(max(@dialog_height, 142 + length(lines) * 20), vh - 24)
    button_y = height - @button_height - 22
    shell = ScenicWidgets.ModalShell.bounds(data.frame, {width, height})
    Map.merge(shell, %{lines: lines, buttons: button_bounds(data.buttons, width, button_y)})
  end

  defp wrap_message(message, width) do
    message
    |> String.split("\n", trim: false)
    |> Enum.flat_map(fn
      "" ->
        [""]

      paragraph ->
        wrap_words(
          paragraph |> String.split() |> Enum.flat_map(&cut_word(&1, width)),
          width,
          "",
          []
        )
    end)
  end

  # A word wider than a line (a long file name, a path) has no space to break
  # at: drawn whole it ran out past the dialog's edge (QA B-217). Cut it into
  # line-sized pieces instead.
  defp cut_word(word, width) do
    word |> String.graphemes() |> Enum.chunk_every(width) |> Enum.map(&Enum.join/1)
  end

  defp wrap_words([], _width, "", acc), do: Enum.reverse(acc)
  defp wrap_words([], _width, line, acc), do: Enum.reverse([line | acc])

  defp wrap_words([word | rest], width, line, acc) do
    candidate = if line == "", do: word, else: line <> " " <> word

    if String.length(candidate) <= width do
      wrap_words(rest, width, candidate, acc)
    else
      if line == "" do
        wrap_words(rest, width, word, acc)
      else
        wrap_words(rest, width, word, [line | acc])
      end
    end
  end

  defp emit_response(scene, action) do
    id = scene.assigns.id
    Scenic.Scene.send_parent_event(scene, {:confirm_dialog_response, id, action})
    {:noreply, scene}
  end

  defp action_present?(buttons, action) do
    Enum.any?(buttons, fn {a, _} -> a == action end)
  end

  # A %Widgex.Frame{} matches the first clause (its :size has width/height).
  # No fabricated fallback — an unrecognised frame shape is a caller bug and
  # should crash here, not mis-centre the dialog against an invented 800x600.
  defp viewport_size(%{size: %{width: w, height: h}}), do: {w, h}
  defp viewport_size({w, h}) when is_number(w) and is_number(h), do: {w, h}
end
