# The React dev server (Vite) runs on a different origin.
Rails.application.config.middleware.insert_before 0, Rack::Cors do
  allow do
    origins ENV.fetch("CORS_ORIGINS", "http://localhost:5173").split(",")
    resource "/api/*", headers: :any, methods: %i[get post delete options]
  end
end
