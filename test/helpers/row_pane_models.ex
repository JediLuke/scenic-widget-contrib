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

  def bare, do: %{lines: [], close?: false, filter: nil, buttons: []}
end
