# frozen_string_literal: true

require "spec_helper"

describe "Subscription reactivation price update" do
  let(:product) do
    recurrence_price_values = [
      { monthly: { enabled: true, price: 3 } },
      { monthly: { enabled: true, price: 5 } }
    ]
    create(:membership_product_with_preset_tiered_pricing, recurrence_price_values:)
  end
  let(:tier) { product.tiers.first }
  let(:purchase) { create(:membership_purchase, link: product, variant_attributes: [tier]) }
  let(:subscription) { purchase.subscription }

  describe "#resubscribe!" do
    context "when tier has apply_price_changes_to_existing_memberships enabled" do
      before do
        tier.update!(apply_price_changes_to_existing_memberships: true, subscription_price_change_effective_date: 7.days.from_now.to_date)
      end

      it "creates a plan change when reactivating after tier price changed" do
        original_price = subscription.original_purchase.displayed_price_cents
        new_tier_price = original_price + 2_00
        tier.prices.alive.is_buy.find_by(recurrence: "monthly").update!(price_cents: new_tier_price)
        subscription.cancel_effective_immediately!

        expect do
          subscription.resubscribe!
        end.to change { subscription.subscription_plan_changes.for_product_price_change.count }.by(1)

        plan_change = subscription.subscription_plan_changes.for_product_price_change.alive.last
        expect(plan_change.tier).to eq(tier)
        expect(plan_change.perceived_price_cents).to eq(new_tier_price)
        expect(plan_change.effective_on).to eq(Time.current.to_date)
        expect(plan_change.notified_subscriber_at).to be_present
      end

      it "does not create a plan change when price has not changed" do
        # Ensure displayed_price_cents matches what set_price_and_rate would calculate
        current_tier_price = tier.prices.alive.is_buy.find_by(recurrence: "monthly").price_cents
        subscription.original_purchase.update!(displayed_price_cents: current_tier_price)
        subscription.cancel_effective_immediately!

        expect do
          subscription.resubscribe!
        end.not_to change { SubscriptionPlanChange.count }
      end

      it "replaces existing price change plan changes" do
        new_tier_price = subscription.original_purchase.displayed_price_cents + 2_00
        tier.prices.alive.is_buy.find_by(recurrence: "monthly").update!(price_cents: new_tier_price)
        old_plan_change = subscription.subscription_plan_changes.create!(
          tier: tier,
          recurrence: "monthly",
          perceived_price_cents: 2_50,
          for_product_price_change: true,
          effective_on: 7.days.from_now.to_date,
        )
        subscription.cancel_effective_immediately!

        subscription.resubscribe!

        expect(old_plan_change.reload.deleted_at).to be_present
        expect(subscription.subscription_plan_changes.for_product_price_change.alive.count).to eq(1)
      end
    end

    context "when tier has apply_price_changes_to_existing_memberships disabled" do
      it "does not create a plan change" do
        new_tier_price = subscription.original_purchase.displayed_price_cents + 2_00
        tier.prices.alive.is_buy.find_by(recurrence: "monthly").update!(price_cents: new_tier_price)
        subscription.cancel_effective_immediately!

        expect do
          subscription.resubscribe!
        end.not_to change { SubscriptionPlanChange.count }
      end
    end

    context "when subscription is an installment plan" do
      it "does not create a plan change" do
        tier.update!(apply_price_changes_to_existing_memberships: true, subscription_price_change_effective_date: 7.days.from_now.to_date)
        new_tier_price = subscription.original_purchase.displayed_price_cents + 2_00
        tier.prices.alive.is_buy.find_by(recurrence: "monthly").update!(price_cents: new_tier_price)
        subscription.update_flag!(:is_installment_plan, true, true)
        subscription.reload
        subscription.cancel_effective_immediately!

        expect do
          subscription.resubscribe!
        end.not_to change { SubscriptionPlanChange.count }
      end
    end

    context "when subscription is pending cancellation (not deactivated)" do
      it "does not create a plan change" do
        tier.update!(apply_price_changes_to_existing_memberships: true, subscription_price_change_effective_date: 7.days.from_now.to_date)
        new_tier_price = subscription.original_purchase.displayed_price_cents + 2_00
        tier.prices.alive.is_buy.find_by(recurrence: "monthly").update!(price_cents: new_tier_price)
        subscription.cancel!

        expect do
          subscription.resubscribe!
        end.not_to change { SubscriptionPlanChange.count }
      end
    end
  end
end
