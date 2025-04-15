namespace :informers do
  desc 'Download model'
  task :dowload_model => :environment  do
    VectorEmbedding::Model.embed('hello')
    puts "Successfully downloaded #{VectorEmbedding::Model::MODEL_ID}"
  end
end
