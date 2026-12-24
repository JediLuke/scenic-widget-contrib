defmodule ScenicWidgets.TestHelpers.RowPaneModels do
  @moduledoc "Rows and models for the RowPane tests, every key filled in."

  def row(id, extra \\ %{}) do
    Map.merge(
      %{
        id: id,
        label: "row #{inspect(id)}",
        sublabel: nil,
        depth: 0,
        kind: :leaf,
        badge: nil,
        trailing: [],
        marker: nil,
        struck?: false,
        actions: [],
        check: nil
      },
      extra
    )
  end

  def model(rows, extra \\ %{}) do
    header = %{
      lines: [
        %{text: "Title", tone: :text, id: nil},
        %{text: "what it is compared with", tone: :dim, id: :base}
      ],
      close?: true,
      filter: %{placeholder: "filter…"},
      buttons: [
        %{id: :tree, glyph: "T", tooltip: "Show as a tree", active?: true},
        %{id: :more, glyph: "v", tooltip: "More", active?: false}
      ]
    }

    Map.merge(%{rows: rows, selected_id: nil, busy?: false, header: header, empty: nil}, extra)
  end

  @doc "A pane as a SearchPane looks: a title, a gear with settings, bars over its parts."
  def titled(rows, header \\ %{}) do
    alias ScenicWidgets.Menu.Model

    header =
      Map.merge(
        %{
          title: "MY ROWS",
          settings: [
            %Model.Toggle{id: :all, label: "Show all", checked?: false, tooltip: "Every one"},
            %Model.Segmented{id: :look, label: "Show as", value: :tree, options: [:tree, :list]},
            %Model.Select{
              id: :order,
              label: "Sorted by",
              value: :name,
              options: [name: "Name", size: "Size"],
              option_width: 90
            },
            %Model.Item{id: :edit, label: "Edit…"}
          ],
          controls: [
            %{
              kind: :segmented,
              options: [
                %{id: :mine, label: "Mine", active?: true, tooltip: "Those of mine\nand no more"},
                %{id: :theirs, label: "Theirs", active?: false, tooltip: nil}
              ]
            }
          ],
          lines: [],
          close?: true,
          filter: nil,
          buttons: []
        },
        header
      )

    model(rows, %{header: header, actions: :always, sublabels: :inline})
  end

  def section(id, count, extra \\ %{}) do
    given = %{
      kind: :section,
      label: "#{id}",
      expanded?: true,
      trailing: [%{text: "#{count}", tone: :dim}],
      actions: [%{id: :add, glyph: "+", tooltip: "Add all"}]
    }

    row({:section, id}, Map.merge(given, extra))
  end

  def bare, do: %{lines: [], close?: false, filter: nil, buttons: []}
end
