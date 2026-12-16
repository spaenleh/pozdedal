defmodule PozdedalWeb.HomeLive do
  @moduledoc """
  Start page: choose a nickname, open an online game or join one by code,
  get back to one's unfinished games, or start a hot-seat game.
  """

  use PozdedalWeb, :live_view

  alias Pozdedal.{Catalog, Play}
  alias PozdedalWeb.Guest

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(
       page_title: "Pozdedal",
       sets: Catalog.list_card_sets!(),
       editing_name?: false,
       code_form: to_form(%{"code" => ""}, as: :join),
       create_form: to_form(%{"set" => ""}, as: :create)
     )
     |> assign_player_data()}
  end

  defp assign_player_data(socket) do
    player = socket.assigns.current_player

    assign(socket,
      matches: if(player, do: Play.active_matches!(player.id), else: []),
      name_form: to_form(%{"nickname" => (player && player.nickname) || ""}, as: :guest)
    )
  end

  @impl true
  def handle_event("nickname", %{"guest" => %{"nickname" => nickname}}, socket) do
    case Guest.register(socket, nickname) do
      {:ok, socket} ->
        {:noreply,
         socket |> clear_flash() |> assign(editing_name?: false) |> assign_player_data()}

      {:error, message} ->
        {:noreply, put_flash(socket, :error, message)}
    end
  end

  def handle_event("edit_name", _params, socket),
    do: {:noreply, assign(socket, editing_name?: true)}

  def handle_event("create", params, socket) do
    set_id =
      case params do
        %{"create" => %{"set" => id}} when id != "" -> id
        _ -> nil
      end

    case Play.open(socket.assigns.current_player, set_id) do
      {:ok, match} -> {:noreply, push_navigate(socket, to: ~p"/g/#{match.code}")}
      {:error, _} -> {:noreply, put_flash(socket, :error, "Could not open a game.")}
    end
  end

  def handle_event("join", %{"join" => %{"code" => code}}, socket) do
    case code |> String.trim() |> String.upcase() do
      "" -> {:noreply, put_flash(socket, :error, "Enter the code of the game.")}
      code -> {:noreply, push_navigate(socket, to: ~p"/g/#{code}")}
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash}>
      <div class="mx-auto max-w-xl space-y-8">
        <div class="text-center space-y-2">
          <h1 class="text-4xl font-bold tracking-tight">Pozdedal</h1>
          <p class="text-base-content/70">
            Lay maze cards, join the corridors, harvest the treasures.
          </p>
        </div>

        <section :if={!@current_player or @editing_name?} class="rounded-2xl bg-base-200 p-6">
          <.form for={@name_form} id="nickname-form" phx-submit="nickname" class="space-y-2">
            <.input
              field={@name_form[:nickname]}
              label="Your nickname"
              placeholder="e.g. Ariadne"
              autocomplete="nickname"
              maxlength="24"
              required
            />
            <button id="save-nickname" class="btn btn-primary w-full">
              {if @current_player, do: "Rename", else: "Continue"}
            </button>
          </.form>
        </section>

        <%= if @current_player && !@editing_name? do %>
          <p id="greeting" class="text-center">
            Playing as <strong>{@current_player.nickname}</strong>
            <button id="edit-name" phx-click="edit_name" class="link link-hover text-sm ml-1">
              change
            </button>
          </p>

          <section class="grid gap-4 sm:grid-cols-2">
            <.form
              for={@create_form}
              id="create-form"
              phx-submit="create"
              class="rounded-2xl bg-base-200 p-5 flex flex-col gap-3"
            >
              <h2 class="font-semibold">Online game</h2>
              <p class="text-sm text-base-content/70 flex-1">
                Open a table and send the link to up to three friends.
              </p>
              <.input
                :if={length(@sets) > 1}
                field={@create_form[:set]}
                type="select"
                label="Card set"
                options={Enum.map(@sets, &{&1.name, &1.id})}
              />
              <button id="create-game" class="btn btn-primary">Open a table</button>
            </.form>

            <.form
              for={@code_form}
              id="join-form"
              phx-submit="join"
              class="rounded-2xl bg-base-200 p-5 flex flex-col gap-3"
            >
              <h2 class="font-semibold">Join a game</h2>
              <p class="text-sm text-base-content/70 flex-1">Got a code from a friend?</p>
              <.input
                field={@code_form[:code]}
                placeholder="CODE"
                autocomplete="off"
                class="input w-full uppercase tracking-widest"
              />
              <button id="join-game" class="btn">Join</button>
            </.form>
          </section>

          <section :if={@matches != []} id="my-games" class="space-y-2">
            <h2 class="font-semibold">Your games</h2>
            <.link
              :for={match <- @matches}
              id={"my-game-#{match.code}"}
              navigate={~p"/g/#{match.code}"}
              class="flex items-center justify-between rounded-xl bg-base-200 px-4 py-3 transition hover:bg-base-300"
            >
              <span>
                <span class="font-mono tracking-widest">{match.code}</span>
                <span class="text-sm text-base-content/70 ml-2">
                  {Enum.map_join(match.seats, ", ", & &1.player.nickname)}
                </span>
              </span>
              <span class="badge badge-sm">
                {if match.status == :lobby, do: "waiting", else: "playing"}
              </span>
            </.link>
          </section>
        <% end %>

        <p class="text-center text-sm">
          <.link navigate={~p"/local"} id="hot-seat-link" class="link link-hover">
            Or play on this screen, passing it around (hot-seat)
          </.link>
        </p>
      </div>
    </Layouts.app>
    """
  end
end
