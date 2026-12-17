require "rails_helper"

RSpec.describe ResourcesHelper, type: :helper do
  describe ".cost_series_legend_label_for" do
    it "never duplicates the AWS prefix on Cost Explorer service codes" do
      expect(described_class.cost_series_legend_label_for("AWS Cost Explorer")).to eq("AWS Cost Explorer")
      expect(described_class.cost_series_legend_label_for("AWS Glue")).to eq("AWS Glue")
      expect(described_class.cost_series_legend_label_for("AWS Data Transfer")).to eq("AWS Data Transfer")
      expect(described_class.cost_series_legend_label_for("AmazonCloudWatch")).to eq("AWS CloudWatch")
      expect(described_class.cost_series_legend_label_for("Amazon Simple Queue Service")).to eq("AWS SQS")
      expect(described_class.cost_series_legend_label_for("Amazon Route 53")).to eq("AWS Route 53")
      expect(described_class.cost_series_legend_label_for("EC2 - Other")).to eq("AWS EC2 - Other")
      expect(described_class.cost_series_legend_label_for("Amazon Elastic Compute Cloud - Compute")).to eq("AWS EC2")
    end
  end

  describe "#cost_series_color" do
    it "assigns distinct colors across unmapped Cost Explorer services" do
      colors = (0..5).map { |idx| helper.cost_series_color("AWS Custom Service #{idx}", index: idx) }
      expect(colors.uniq.size).to eq(6)
    end
  end
end
