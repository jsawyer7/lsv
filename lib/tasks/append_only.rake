namespace :append_only do
  desc 'Install the append-only triggers (schema.rb cannot hold triggers; run after db:schema:load)'
  task install: :environment do
    require Rails.root.join('lib/append_only_table')
    AppendOnlyTable.install_all!
  end
end

%w[db:schema:load db:test:load_schema].each do |name|
  Rake::Task[name].enhance { Rake::Task['append_only:install'].invoke } if Rake::Task.task_defined?(name)
end
