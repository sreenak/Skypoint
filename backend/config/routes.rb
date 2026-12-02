Rails.application.routes.draw do
  get "up" => proc { [200, { "content-type" => "text/plain" }, ["ok"]] }

  namespace :api do
    resource  :summary, only: :show, controller: :summary
    resources :loads, only: %i[index show create]
    resources :issues, only: :index
    resources :countries, only: %i[index show]
    # member keys look like "ID:223457" or "NAME:MIKE"
    resources :members, only: :show, param: :key, constraints: { key: %r{[^/]+} }
    resources :redemptions, only: :index

    post "demo/reset", to: "demo#reset"
    post "demo/load_samples", to: "demo#load_samples"
  end
end
