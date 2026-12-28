class ResolutionReport < ApplicationRecord
  validates :period, presence: true, format: {
    with: /\A\d{4}-(0[1-9]|1[0-2])\z/,
    message: "must be in YYYY-MM format (e.g., 2026-08)"
  }
  validates :prefix, presence: true, length: { maximum: 80 }

  validates :total_attempted_resolutions,
            :successful_resolutions,
            :failed_resolutions,
            :total_unique_dois,
            :unique_doi_successes,
            :unique_doi_failures,
            numericality: { only_integer: true, greater_than_or_equal_to: 0 }

  validates :prefix,
          presence: true,
          length: { maximum: 80 },
          uniqueness: {
            scope: :period,
            case_sensitive: false,
            message: "already has a report for this period"
          }

  scope :chronological, -> { order(period: :asc, prefix: :asc) }
  scope :newest_first, -> { order(period: :desc, prefix: :asc) }

  def self.totals_for_prefixes(prefix_ids)
    where(prefix: prefix_ids).
      group(:period).
      order(period: :desc).
      limit(25).
      pluck(
        :period,
        "SUM(total_attempted_resolutions)",
        "SUM(successful_resolutions)",
        "SUM(failed_resolutions)",
        "SUM(total_unique_dois)",
        "SUM(unique_doi_successes)",
        "SUM(unique_doi_failures)"
      ).map do |period, attempted, successful, failed, unique_dois, unique_successes, unique_failures|
        {
          period: period,
          summaryMetrics: {
            totalAttemptedResolutions: attempted.to_i,
            successfulResolutions: successful.to_i,
            failedResolutions: failed.to_i,
            totalUniqueDois: unique_dois.to_i,
            uniqueDoiSuccesses: unique_successes.to_i,
            uniqueDoiFailures: unique_failures.to_i
          }
        }
      end
  end

  # Converts "2026-08" -> "202608"
  def compact_period
    period&.delete("-")
  end

  # Converts "202608" -> "2026-08" (leaves "2026-08" unchanged if already formatted)
  def self.format_period(raw_period)
    return nil if raw_period.blank?

    str = raw_period.to_s.strip
    return "#{str[0, 4]}-#{str[4, 2]}" if str.match?(/\A\d{6}\z/)

    str
  end

  def formatted_period(format = "%B %Y")
    Date.strptime(period, "%Y-%m").strftime(format)
  end

  def s3_bucket
    Rails.application.config.resolution_reports["bucket"]
  end

  def s3_key
    formatted_period = period.to_s.delete("-")
    "#{formatted_period}/#{prefix}.json"
  end
end
