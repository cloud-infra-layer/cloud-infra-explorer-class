SimpleCov.configure do
  enable_coverage :branch
  merge_timeout 3600

  skip "/spec/"
  skip "/test/"
  skip "/features/"
  skip "/config/"
  skip "/db/"

  group "Services", "app/services"
end
