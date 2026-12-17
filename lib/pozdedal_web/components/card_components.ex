defmodule PozdedalWeb.CardComponents do
  @moduledoc """
  SVG rendering of cards. Cells on a 5×5 card are not all the same width,
  matching the physical cards: half-width border walls, wide corridors and a
  narrower wall band in the middle.
  """

  use Phoenix.Component

  alias Pozdedal.Engine.Card

  @wall "#2d6a4f"
  @wall_edge "#1b1b2f"
  @path "#fff3d6"

  @emoji %{
    bat: "🦇",
    beetle: "🪲",
    book: "📕",
    candelabra: "🕯️",
    cat: "🐈‍⬛",
    chest: "🧰",
    crown: "👑",
    dagger: "🗡️",
    dragon: "🐉",
    dwarf: "🧌",
    genie: "🧞",
    ghost: "👻",
    gem: "💎",
    goblet: "🏆",
    gold_sack: "💰",
    helmet: "🪖",
    key: "🔑",
    lizard: "🦎",
    map: "🗺️",
    mouse: "🐭",
    owl: "🦉",
    potion: "🧪",
    ring: "💍",
    spider: "🕷️",
    unicorn: "🦄"
  }

  @doc "A placeholder icon for a treasure kind (to be replaced by our own SVG art)."
  def treasure_emoji(kind), do: Map.get(@emoji, kind, "❓")

  @doc "A readable name for a treasure kind."
  def treasure_label(kind), do: kind |> Atom.to_string() |> String.replace("_", " ")

  attr :card, Card, required: true
  attr :id, :string, default: nil
  attr :class, :any, default: nil
  attr :editable, :boolean, default: false, doc: "cells emit `cell` click events"
  attr :marked, :list, default: [], doc: "cells drawn with a selection ring"
  attr :rest, :global, include: ~w(x y width height)

  def card_svg(assigns) do
    assigns = assign(assigns, :cells, layout(assigns.card))

    ~H"""
    <svg id={@id} viewBox="0 0 100 100" class={@class} {@rest}>
      <rect x="0" y="0" width="100" height="100" rx="6" fill={wall()} />
      <rect
        :for={c <- @cells}
        :if={c.path?}
        x={c.px - 0.5}
        y={c.py - 0.5}
        width={c.w + 1}
        height={c.h + 1}
        fill={path()}
        shape-rendering="crispEdges"
      />
      <rect
        x="1.25"
        y="1.25"
        width="97.5"
        height="97.5"
        rx="6"
        fill="none"
        stroke={wall_edge()}
        stroke-width="2.5"
      />
      <text
        :for={c <- @cells}
        :if={c.treasure}
        x={c.px + c.w / 2}
        y={c.py + c.h / 2}
        font-size={min(c.w, c.h) * 0.75}
        text-anchor="middle"
        dominant-baseline="central"
      >
        {treasure_emoji(c.treasure)}
      </text>
      <rect
        :for={c <- @cells}
        :if={{c.x, c.y} in @marked}
        x={c.px + 1}
        y={c.py + 1}
        width={c.w - 2}
        height={c.h - 2}
        rx="2"
        fill="none"
        stroke="#e0a100"
        stroke-width="1.5"
      />
      <rect
        :for={c <- @cells}
        :if={@editable}
        x={c.px}
        y={c.py}
        width={c.w}
        height={c.h}
        fill="transparent"
        stroke="#00000022"
        stroke-dasharray="1 1"
        stroke-width="0.4"
        class="cursor-pointer hover:fill-amber-300/30"
        phx-click="cell"
        phx-value-x={c.x}
        phx-value-y={c.y}
      />
    </svg>
    """
  end

  defp wall, do: @wall
  defp wall_edge, do: @wall_edge
  defp path, do: @path

  defp layout(card) do
    offsets = offsets(card.size)

    for y <- 0..(card.size - 1), x <- 0..(card.size - 1) do
      {px, w} = Enum.at(offsets, x)
      {py, h} = Enum.at(offsets, y)

      %{
        x: x,
        y: y,
        px: px,
        py: py,
        w: w,
        h: h,
        path?: MapSet.member?(card.paths, {x, y}),
        treasure: Map.get(card.treasures, {x, y})
      }
    end
  end

  # {start, length} of each row/column on a 100-unit card.
  defp offsets(size) do
    weights =
      case size do
        5 -> [0.5, 1.5, 1, 1.5, 0.5]
        n -> List.duplicate(1, n)
      end

    unit = 100 / Enum.sum(weights)

    {spans, _} =
      Enum.map_reduce(weights, 0, fn weight, start ->
        {{start * unit, weight * unit}, start + weight}
      end)

    spans
  end
end
