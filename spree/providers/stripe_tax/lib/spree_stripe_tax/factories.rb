Dir["#{File.dirname(__FILE__)}/testing_support/factories/**/*.rb"].sort.each { |file| load File.expand_path(file) }
