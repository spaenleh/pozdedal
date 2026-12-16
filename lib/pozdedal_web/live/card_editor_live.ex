defmodule PozdedalWeb.CardEditorLive do
  @moduledoc """
  Development tool to check and fix card designs: pick a card from the set,
  click cells to toggle wall/path, move treasures, change their kinds, save,
  and export the set back to `priv/card_sets/<name>.json`.
  """

  use PozdedalWeb, :live_view

  alias Pozdedal.Catalog
  alias Pozdedal.Catalog.CardDraft
  alias Pozdedal.Engine.{Card, Treasures}

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     assign(socket,
       page_title: "Card editor",
       sets: Catalog.list_card_sets!(),
       set: nil,
       mode: :walls
     )}
  end

  @impl true
  def handle_params(%{"set_id" => set_id} = params, _uri, socket) do
    socket =
      if socket.assigns.set && socket.assigns.set.id == set_id,
        do: socket,
        else: load_set(socket, set_id)

    code = params["card"] || hd(socket.assigns.cards).code
    {:noreply, select(socket, code)}
  end

  def handle_params(_params, _uri, socket), do: {:noreply, assign(socket, set: nil)}

  @impl true
  def handle_event("cell", %{"x" => x, "y" => y}, socket) do
    {x, y} = {String.to_integer(x), String.to_integer(y)}

    draft =
      case socket.assigns.mode do
        :walls -> CardDraft.toggle(socket.assigns.draft, x, y)
        {:treasure, n} -> CardDraft.place(socket.assigns.draft, n, x, y)
      end

    {:noreply, socket |> assign(mode: :walls) |> put_draft(draft)}
  end

  def handle_event("mode", %{"mode" => "walls"}, socket),
    do: {:noreply, assign(socket, mode: :walls)}

  def handle_event("mode", %{"mode" => n}, socket),
    do: {:noreply, assign(socket, mode: {:treasure, String.to_integer(n)})}

  def handle_event("kinds", params, socket) do
    draft =
      Enum.reduce([1, 2], socket.assigns.draft, fn n, d ->
        case params["t#{n}"] do
          nil -> d
          kind -> CardDraft.set_kind(d, n, kind)
        end
      end)

    {:noreply, put_draft(socket, draft)}
  end

  def handle_event("rotate", _params, socket) do
    {:ok, card} = CardDraft.to_engine(socket.assigns.draft)
    {rows, treasures} = card |> Card.rotate(1) |> Card.to_rows()
    {:noreply, put_draft(socket, %{socket.assigns.draft | rows: rows, treasures: treasures})}
  end

  def handle_event("reset", _params, socket),
    do: {:noreply, select(socket, socket.assigns.card.code)}

  def handle_event("save", _params, socket) do
    %{card: card, draft: draft} = socket.assigns

    case Catalog.update_card(card, %{rows: draft.rows, treasures: draft.treasures}) do
      {:ok, _} ->
        {:noreply,
         socket
         |> load_set(socket.assigns.set.id)
         |> select(card.code)
         |> put_flash(:info, "Card #{card.code} saved")}

      {:error, error} ->
        {:noreply, put_flash(socket, :error, "Not saved: #{Exception.message(error)}")}
    end
  end

  def handle_event("export", _params, socket) do
    set = socket.assigns.set
    path = Path.join([File.cwd!(), "priv", "card_sets", file_name(set.name)])
    File.write!(path, Catalog.export(set))
    {:noreply, put_flash(socket, :info, "Exported to #{Path.relative_to_cwd(path)}")}
  end

  defp load_set(socket, set_id) do
    set = set_id |> Catalog.get_card_set!() |> Ash.load!(:cards)
    assign(socket, set: set, cards: set.cards)
  end

  defp select(socket, code) do
    card = Enum.find(socket.assigns.cards, &(&1.code == code)) || hd(socket.assigns.cards)
    socket |> assign(card: card, mode: :walls) |> put_draft(CardDraft.new(card))
  end

  defp put_draft(socket, draft) do
    {:ok, preview} = CardDraft.to_engine(draft)
    card = socket.assigns.card

    assign(socket,
      draft: draft,
      preview: preview,
      dirty?: draft.rows != card.rows or draft.treasures != card.treasures,
      kinds_form:
        to_form(%{"t1" => Enum.at(draft.treasures, 0), "t2" => Enum.at(draft.treasures, 1)})
    )
  end

  defp file_name(name),
    do: (name |> String.downcase() |> String.replace(~r/[^a-z0-9]+/, "_")) <> ".json"

  defp kind_options,
    do: Enum.map(Treasures.kinds(), &{"#{treasure_emoji(&1)} #{treasure_label(&1)}", &1})

  defp treasure_cell(draft, n) do
    marker = Integer.to_string(n)

    Enum.find_value(Enum.with_index(draft.rows), fn {row, y} ->
      case :binary.match(row, marker) do
        {x, 1} -> {x, y}
        :nomatch -> nil
      end
    end)
  end

  @impl true
  def render(%{set: nil} = assigns) do
    ~H"""
    <Layouts.app flash={@flash}>
      <h1 class="text-2xl font-bold">Card sets</h1>
      <p :if={@sets == []} class="text-base-content/70">
        No card set yet. Run <code>mix run priv/repo/seeds.exs</code> to import the original set.
      </p>
      <ul id="card-sets" class="space-y-2">
        <li :for={set <- @sets}>
          <.link navigate={~p"/editor/#{set.id}"} class="link link-primary text-lg">{set.name}</.link>
        </li>
      </ul>
    </Layouts.app>
    """
  end

  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash}>
      <div class="flex items-center justify-between">
        <h1 class="text-2xl font-bold">
          <.link navigate={~p"/editor"} class="text-base-content/60 hover:underline">Card sets</.link>
          / {@set.name}
        </h1>
        <button id="export-set" phx-click="export" class="btn btn-sm btn-outline">
          Export JSON
        </button>
      </div>

      <div class="grid gap-8 lg:grid-cols-[minmax(0,1fr)_22rem]">
        <section
          id="card-grid"
          class="grid grid-cols-5 sm:grid-cols-8 lg:grid-cols-10 gap-2 content-start"
        >
          <.link
            :for={card <- @cards}
            id={"thumb-#{card.code}"}
            patch={~p"/editor/#{@set.id}?card=#{card.code}"}
            class={[
              "rounded-lg p-1 transition hover:bg-base-200",
              card.code == @card.code && "ring-2 ring-amber-500 bg-base-200"
            ]}
          >
            <.card_svg card={Catalog.Card.to_engine!(card)} class="w-full" />
            <span class="block text-center text-xs text-base-content/60">{card.code}</span>
          </.link>
        </section>

        <section id="card-detail" class="space-y-4">
          <h2 class="text-lg font-semibold">
            Card {@card.code}
            <span :if={@dirty?} class="badge badge-warning badge-sm ml-2">unsaved</span>
          </h2>

          <.card_svg
            id="card-canvas"
            card={@preview}
            editable
            marked={
              case @mode do
                {:treasure, n} -> [treasure_cell(@draft, n)]
                :walls -> []
              end
            }
            class="w-full max-w-sm rounded-xl shadow-lg"
          />

          <p class="text-sm text-base-content/70">
            <%= case @mode do %>
              <% :walls -> %>
                Click a cell to switch wall ↔ path.
              <% {:treasure, n} -> %>
                Click the cell where treasure {n} goes.
            <% end %>
          </p>

          <.form for={@kinds_form} id="kinds-form" phx-change="kinds" class="space-y-2">
            <div :for={n <- [1, 2]} class="flex items-end gap-2">
              <div class="flex-1">
                <.input
                  field={@kinds_form[:"t#{n}"]}
                  type="select"
                  label={"Treasure #{n}"}
                  options={kind_options()}
                />
              </div>
              <button
                type="button"
                id={"move-t#{n}"}
                phx-click="mode"
                phx-value-mode={n}
                class={["btn btn-sm mb-2", @mode == {:treasure, n} && "btn-warning"]}
              >
                Move
              </button>
            </div>
          </.form>

          <div class="flex flex-wrap gap-2">
            <button id="rotate-card" phx-click="rotate" class="btn btn-sm btn-ghost">
              <.icon name="hero-arrow-path" class="size-4" /> Rotate
            </button>
            <button id="reset-card" phx-click="reset" class="btn btn-sm btn-ghost" disabled={!@dirty?}>
              Reset
            </button>
            <button id="save-card" phx-click="save" class="btn btn-sm btn-primary" disabled={!@dirty?}>
              Save
            </button>
          </div>

          <pre class="text-sm bg-base-200 rounded p-2 leading-tight">{Enum.join(@draft.rows, "\n")}</pre>
        </section>
      </div>
    </Layouts.app>
    """
  end
end
