#!/usr/bin/env ruby
# frozen_string_literal: true

#
# Compare SLES_IMAGE_TAGS in the docker hypervisor with the bci-init tags on
# registry.suse.com.
#
# SUSE publishes no major version tags for bci-init, so SLES is pinned to
# service pack tags. Nothing else notices a newer service pack or a new major
# release.
#
# Usage: bundle exec ruby .github/scripts/sles-image-check.rb
#
# Prints a Markdown list of what is out of date and exits 1, or exits 0 when
# every pinned tag is the newest service pack. Any other failure, such as the
# registry not answering, exits 2.

require 'json'
require 'net/http'
require 'uri'
require 'beaker-hostgenerator/hypervisor/docker'

REPOSITORY = 'bci/bci-init'

def registry_tags
  auth = URI('https://scc.suse.com/api/registry/authorize')
  auth.query = URI.encode_www_form(service: 'SUSE Linux Docker Registry', scope: "repository:#{REPOSITORY}:pull")
  token = JSON.parse(Net::HTTP.get(auth)).fetch('token')

  uri = URI("https://registry.suse.com/v2/#{REPOSITORY}/tags/list?n=10000")
  response = Net::HTTP.get_response(uri, 'Authorization' => "Bearer #{token}")
  raise "#{uri}: HTTP #{response.code}" unless response.is_a?(Net::HTTPSuccess)

  JSON.parse(response.body).fetch('tags')
end

# The newest service pack tag of each major release, e.g. { '16' => '16.1' }
def newest_service_packs(tags)
  tags.grep(/\A\d+\.\d+\z/)
      .group_by { |tag| tag.split('.').first }
      .transform_values { |service_packs| service_packs.max_by { |tag| Gem::Version.new(tag) } }
end

def findings(pinned, tags)
  newest = newest_service_packs(tags)

  messages = pinned.filter_map do |major, tag|
    if !tags.include?(tag)
      "SLES #{major}: pinned tag `#{tag}` is not on the registry"
    elsif Gem::Version.new(newest[major]) > Gem::Version.new(tag)
      "SLES #{major}: `#{newest[major]}` is available, pinned to `#{tag}`"
    end
  end

  newest_pinned = pinned.keys.map(&:to_i).max
  newest.each do |major, tag|
    next unless major.to_i > newest_pinned

    messages << "SLES #{major}: `#{tag}` is available, but there is no SLES #{major} platform"
  end

  messages
end

begin
  messages = findings(BeakerHostGenerator::Hypervisor::Docker::SLES_IMAGE_TAGS, registry_tags)
rescue StandardError => e
  warn "Could not check the #{REPOSITORY} tags: #{e.message}"
  exit 2
end

exit 0 if messages.empty?

messages.each { |message| puts "- #{message}" }
exit 1
