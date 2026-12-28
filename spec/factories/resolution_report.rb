# frozen_string_literal: true

FactoryBot.define do
  factory :resolution_report do
    sequence(:prefix) { |n| "10.600#{n}" }
    period { "2026-08" }
    total_attempted_resolutions { 100 }
    successful_resolutions { 80 }
    failed_resolutions { 20 }
    total_unique_dois { 30 }
    unique_doi_successes { 25 }
    unique_doi_failures { 5 }
  end
end
