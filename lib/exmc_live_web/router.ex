defmodule ExmcLiveWeb.Router do
  use ExmcLiveWeb, :router

  pipeline :browser do
    plug :accepts, ["html"]
    plug :fetch_session
    plug :fetch_live_flash
    plug :put_root_layout, html: {ExmcLiveWeb.Layouts, :root}
    plug :protect_from_forgery
    plug :put_secure_browser_headers
  end

  pipeline :api do
    plug :accepts, ["json"]
  end

  scope "/", ExmcLiveWeb do
    pipe_through :browser

    live "/", InferenceLive
    live "/cfd", CfdLive
  end

  # Other scopes may use custom stacks.
  # scope "/api", ExmcLiveWeb do
  #   pipe_through :api
  # end
end
