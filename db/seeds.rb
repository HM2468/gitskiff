Dir[Rails.root.join("db/seeds/*.rb")].sort.each { |f| load f }
