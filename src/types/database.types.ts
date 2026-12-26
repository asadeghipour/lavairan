
export type Json = string | number | boolean | null | { [key: string]: Json | undefined } | Json[]

export type Database = {

  "graphql_public": {
          Tables: {
            [_ in never]: never
          }
          Views: {
            [_ in never]: never
          }
          Functions: {
            "graphql":
{ Args: { "extensions"?: Json,"operationName"?: string,"query"?: string,"variables"?: Json }; Returns: Json
                           }
          }
          Enums: {
            [_ in never]: never
          }
          CompositeTypes: {
            [_ in never]: never
          }
        },"public": {
          Tables: {
            "ad_annual_discount": {
                  Row: {
                    "discount_basis_points": number,"singleton": boolean
                  }
                  ComputedFields: never
                  Insert: {
                    "discount_basis_points": number,"singleton"?: boolean
                  }
                  Update: {
                    "discount_basis_points"?: number,"singleton"?: boolean
                  }
                  Relationships: [

                  ]
                },"ad_checkout_settings": {
                  Row: {
                    "hold_seconds": number,"singleton": boolean
                  }
                  ComputedFields: never
                  Insert: {
                    "hold_seconds"?: number,"singleton"?: boolean
                  }
                  Update: {
                    "hold_seconds"?: number,"singleton"?: boolean
                  }
                  Relationships: [

                  ]
                },"ad_payment_attempts": {
                  Row: {
                    "amount_cents": number,"card_brand": string | null,"card_last_four": string | null,"checkout_token": string | null,"completed_at": string | null,"created_at": string,"currency": string,"customer_ip": unknown,"failure_code": string | null,"id": string,"idempotency_key": string,"invoice_number": string,"operation": string,"owner_id": string,"provider": string,"provider_status": string | null,"provider_transaction_id": string | null,"purchase_id": string,"secret_token": string | null,"session_expires_at": string | null,"status": string,"subscription_id": string | null,"updated_at": string
                  }
                  ComputedFields: never
                  Insert: {
                    "amount_cents": number,"card_brand"?: string | null,"card_last_four"?: string | null,"checkout_token"?: string | null,"completed_at"?: string | null,"created_at"?: string,"currency": string,"customer_ip"?: unknown,"failure_code"?: string | null,"id"?: string,"idempotency_key": string,"invoice_number": string,"operation": string,"owner_id": string,"provider": string,"provider_status"?: string | null,"provider_transaction_id"?: string | null,"purchase_id": string,"secret_token"?: string | null,"session_expires_at"?: string | null,"status": string,"subscription_id"?: string | null,"updated_at"?: string
                  }
                  Update: {
                    "amount_cents"?: number,"card_brand"?: string | null,"card_last_four"?: string | null,"checkout_token"?: string | null,"completed_at"?: string | null,"created_at"?: string,"currency"?: string,"customer_ip"?: unknown,"failure_code"?: string | null,"id"?: string,"idempotency_key"?: string,"invoice_number"?: string,"operation"?: string,"owner_id"?: string,"provider"?: string,"provider_status"?: string | null,"provider_transaction_id"?: string | null,"purchase_id"?: string,"secret_token"?: string | null,"session_expires_at"?: string | null,"status"?: string,"subscription_id"?: string | null,"updated_at"?: string
                  }
                  Relationships: [
                    {
      foreignKeyName: "ad_payment_attempts_purchase_id_fkey"
      columns: ["purchase_id"]
isOneToOne: true
      referencedRelation: "ad_purchases"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "ad_payment_attempts_subscription_id_fkey"
      columns: ["subscription_id"]
isOneToOne: false
      referencedRelation: "ad_subscriptions"
      referencedColumns: ["id"]
    }
                  ]
                },"ad_payment_methods": {
                  Row: {
                    "card_brand": string | null,"card_last_four": string | null,"card_token": string,"customer_code": string | null,"customer_ip": unknown,"owner_id": string,"provider": string,"updated_at": string
                  }
                  ComputedFields: never
                  Insert: {
                    "card_brand"?: string | null,"card_last_four"?: string | null,"card_token": string,"customer_code"?: string | null,"customer_ip": unknown,"owner_id": string,"provider": string,"updated_at"?: string
                  }
                  Update: {
                    "card_brand"?: string | null,"card_last_four"?: string | null,"card_token"?: string,"customer_code"?: string | null,"customer_ip"?: unknown,"owner_id"?: string,"provider"?: string,"updated_at"?: string
                  }
                  Relationships: [

                  ]
                },"ad_payment_reconciliation": {
                  Row: {
                    "created_at": string,"idempotency_key": string,"payment_intent_id": string,"purchase_id": string,"resolved_at": string | null
                  }
                  ComputedFields: never
                  Insert: {
                    "created_at"?: string,"idempotency_key": string,"payment_intent_id": string,"purchase_id": string,"resolved_at"?: string | null
                  }
                  Update: {
                    "created_at"?: string,"idempotency_key"?: string,"payment_intent_id"?: string,"purchase_id"?: string,"resolved_at"?: string | null
                  }
                  Relationships: [
                    {
      foreignKeyName: "ad_payment_reconciliation_purchase_id_fkey"
      columns: ["purchase_id"]
isOneToOne: true
      referencedRelation: "ad_purchases"
      referencedColumns: ["id"]
    }
                  ]
                },"ad_payment_webhook_events": {
                  Row: {
                    "event_id": string,"event_type": string,"id": string,"outcome": string,"provider": string,"received_at": string,"transaction_id": string | null
                  }
                  ComputedFields: never
                  Insert: {
                    "event_id": string,"event_type": string,"id"?: string,"outcome": string,"provider": string,"received_at"?: string,"transaction_id"?: string | null
                  }
                  Update: {
                    "event_id"?: string,"event_type"?: string,"id"?: string,"outcome"?: string,"provider"?: string,"received_at"?: string,"transaction_id"?: string | null
                  }
                  Relationships: [

                  ]
                },"ad_positions": {
                  Row: {
                    "ad_size": Database["public"]['Enums']["ad_size"] | null,"coverage": string,"enabled": boolean,"id": number,"page": string,"position_number": number,"position_type": string,"strategy": Database["public"]['Enums']["ad_rotation_strategy"]
                  }
                  ComputedFields: never
                  Insert: {
                    "ad_size"?: Database["public"]['Enums']["ad_size"] | null,"coverage": string,"enabled"?: boolean,"id"?: never,"page": string,"position_number": number,"position_type": string,"strategy": Database["public"]['Enums']["ad_rotation_strategy"]
                  }
                  Update: {
                    "ad_size"?: Database["public"]['Enums']["ad_size"] | null,"coverage"?: string,"enabled"?: boolean,"id"?: never,"page"?: string,"position_number"?: number,"position_type"?: string,"strategy"?: Database["public"]['Enums']["ad_rotation_strategy"]
                  }
                  Relationships: [

                  ]
                },"ad_pricing_dimensions": {
                  Row: {
                    "ad_size": Database["public"]['Enums']["ad_size"],"coverage": string,"duration_days": number | null,"page": string,"plan_id": string,"position_type": string,"strategy": Database["public"]['Enums']["ad_rotation_strategy"]
                  }
                  ComputedFields: never
                  Insert: {
                    "ad_size": Database["public"]['Enums']["ad_size"],"coverage": string,"duration_days"?: number | null,"page": string,"plan_id": string,"position_type": string,"strategy": Database["public"]['Enums']["ad_rotation_strategy"]
                  }
                  Update: {
                    "ad_size"?: Database["public"]['Enums']["ad_size"],"coverage"?: string,"duration_days"?: number | null,"page"?: string,"plan_id"?: string,"position_type"?: string,"strategy"?: Database["public"]['Enums']["ad_rotation_strategy"]
                  }
                  Relationships: [
                    {
      foreignKeyName: "ad_pricing_dimensions_plan_id_duration_days_fkey"
      columns: ["plan_id","duration_days"]
isOneToOne: false
      referencedRelation: "pricing_plans"
      referencedColumns: ["id","billing_period"]
    },{
      foreignKeyName: "ad_pricing_dimensions_plan_id_fk"
      columns: ["plan_id"]
isOneToOne: true
      referencedRelation: "pricing_plans"
      referencedColumns: ["id"]
    }
                  ]
                },"ad_purchases": {
                  Row: {
                    "ad_id": string,"created_at": string,"expires_at": string | null,"id": string,"inventory_managed": boolean,"is_active": boolean,"owner_id": string,"payment_intent_id": string | null,"payment_verified": boolean,"payment_verified_at": string | null,"payment_verified_idempotency_key": string | null,"plan_id": string,"price_cents_paid": number,"quantity": number,"source_complimentary_grant_id": string | null,"starts_at": string
                  }
                  ComputedFields: never
                  Insert: {
                    "ad_id": string,"created_at"?: string,"expires_at"?: string | null,"id"?: string,"inventory_managed"?: boolean,"is_active"?: boolean,"owner_id": string,"payment_intent_id"?: string | null,"payment_verified"?: boolean,"payment_verified_at"?: string | null,"payment_verified_idempotency_key"?: string | null,"plan_id": string,"price_cents_paid": number,"quantity"?: number,"source_complimentary_grant_id"?: string | null,"starts_at"?: string
                  }
                  Update: {
                    "ad_id"?: string,"created_at"?: string,"expires_at"?: string | null,"id"?: string,"inventory_managed"?: boolean,"is_active"?: boolean,"owner_id"?: string,"payment_intent_id"?: string | null,"payment_verified"?: boolean,"payment_verified_at"?: string | null,"payment_verified_idempotency_key"?: string | null,"plan_id"?: string,"price_cents_paid"?: number,"quantity"?: number,"source_complimentary_grant_id"?: string | null,"starts_at"?: string
                  }
                  Relationships: [
                    {
      foreignKeyName: "ad_purchases_ad_id_fkey"
      columns: ["ad_id"]
isOneToOne: false
      referencedRelation: "advertisements"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "ad_purchases_plan_id_fkey"
      columns: ["plan_id"]
isOneToOne: false
      referencedRelation: "pricing_plans"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "ad_purchases_source_complimentary_grant_id_fkey"
      columns: ["source_complimentary_grant_id"]
isOneToOne: false
      referencedRelation: "complimentary_ad_grants"
      referencedColumns: ["id"]
    }
                  ]
                },"ad_recurring_consent_events": {
                  Row: {
                    "action": string,"amount_cents": number | null,"cadence": string | null,"consent_version": string | null,"created_at": string,"id": string,"owner_id": string,"subscription_id": string,"terms_text": string | null
                  }
                  ComputedFields: never
                  Insert: {
                    "action": string,"amount_cents"?: number | null,"cadence"?: string | null,"consent_version"?: string | null,"created_at"?: string,"id"?: string,"owner_id": string,"subscription_id": string,"terms_text"?: string | null
                  }
                  Update: {
                    "action"?: string,"amount_cents"?: number | null,"cadence"?: string | null,"consent_version"?: string | null,"created_at"?: string,"id"?: string,"owner_id"?: string,"subscription_id"?: string,"terms_text"?: string | null
                  }
                  Relationships: [
                    {
      foreignKeyName: "ad_recurring_consent_events_consent_version_fkey"
      columns: ["consent_version"]
isOneToOne: false
      referencedRelation: "ad_recurring_terms"
      referencedColumns: ["version"]
    },{
      foreignKeyName: "ad_recurring_consent_events_subscription_id_fkey"
      columns: ["subscription_id"]
isOneToOne: false
      referencedRelation: "ad_subscriptions"
      referencedColumns: ["id"]
    }
                  ]
                },"ad_recurring_terms": {
                  Row: {
                    "active": boolean,"created_at": string,"terms": string,"version": string
                  }
                  ComputedFields: never
                  Insert: {
                    "active"?: boolean,"created_at"?: string,"terms": string,"version": string
                  }
                  Update: {
                    "active"?: boolean,"created_at"?: string,"terms"?: string,"version"?: string
                  }
                  Relationships: [

                  ]
                },"ad_reservations": {
                  Row: {
                    "ad_id": string,"ad_size": Database["public"]['Enums']["ad_size"],"category_id": string | null,"coverage": string,"covered_states": (number)[] | null,"created_at": string,"duration_days": number | null,"expires_at": string,"hold_expires_at": string,"id": string,"lane": number,"lifecycle_release_at": string | null,"lifecycle_release_cancelled_at": string | null,"lifecycle_release_reason": string | null,"lifecycle_released_at": string | null,"lifecycle_suspension_id": string | null,"owner_id": string,"page": string,"period_kind": string,"plan_id": string,"position_id": number,"position_type": string,"price_cents": number,"pricing_id": string,"purchase_id": string,"region_id": string | null,"starts_at": string,"state_id": number | null,"status": string,"strategy": Database["public"]['Enums']["ad_rotation_strategy"]
                  }
                  ComputedFields: never
                  Insert: {
                    "ad_id": string,"ad_size": Database["public"]['Enums']["ad_size"],"category_id"?: string | null,"coverage": string,"covered_states"?: (number)[] | null,"created_at"?: string,"duration_days"?: number | null,"expires_at": string,"hold_expires_at": string,"id"?: string,"lane": number,"lifecycle_release_at"?: string | null,"lifecycle_release_cancelled_at"?: string | null,"lifecycle_release_reason"?: string | null,"lifecycle_released_at"?: string | null,"lifecycle_suspension_id"?: string | null,"owner_id": string,"page": string,"period_kind"?: string,"plan_id": string,"position_id": number,"position_type": string,"price_cents": number,"pricing_id": string,"purchase_id": string,"region_id"?: string | null,"starts_at": string,"state_id"?: number | null,"status"?: string,"strategy": Database["public"]['Enums']["ad_rotation_strategy"]
                  }
                  Update: {
                    "ad_id"?: string,"ad_size"?: Database["public"]['Enums']["ad_size"],"category_id"?: string | null,"coverage"?: string,"covered_states"?: (number)[] | null,"created_at"?: string,"duration_days"?: number | null,"expires_at"?: string,"hold_expires_at"?: string,"id"?: string,"lane"?: number,"lifecycle_release_at"?: string | null,"lifecycle_release_cancelled_at"?: string | null,"lifecycle_release_reason"?: string | null,"lifecycle_released_at"?: string | null,"lifecycle_suspension_id"?: string | null,"owner_id"?: string,"page"?: string,"period_kind"?: string,"plan_id"?: string,"position_id"?: number,"position_type"?: string,"price_cents"?: number,"pricing_id"?: string,"purchase_id"?: string,"region_id"?: string | null,"starts_at"?: string,"state_id"?: number | null,"status"?: string,"strategy"?: Database["public"]['Enums']["ad_rotation_strategy"]
                  }
                  Relationships: [
                    {
      foreignKeyName: "ad_reservations_ad_id_fkey"
      columns: ["ad_id"]
isOneToOne: false
      referencedRelation: "advertisements"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "ad_reservations_category_id_fkey"
      columns: ["category_id"]
isOneToOne: false
      referencedRelation: "categories"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "ad_reservations_lifecycle_suspension_id_fkey"
      columns: ["lifecycle_suspension_id"]
isOneToOne: false
      referencedRelation: "admin_customer_lifecycle_suspensions"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "ad_reservations_plan_id_fkey"
      columns: ["plan_id"]
isOneToOne: false
      referencedRelation: "pricing_plans"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "ad_reservations_position_id_fkey"
      columns: ["position_id"]
isOneToOne: false
      referencedRelation: "ad_positions"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "ad_reservations_pricing_id_fkey"
      columns: ["pricing_id"]
isOneToOne: false
      referencedRelation: "pricing"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "ad_reservations_purchase_id_fkey"
      columns: ["purchase_id"]
isOneToOne: true
      referencedRelation: "ad_purchases"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "ad_reservations_region_id_fkey"
      columns: ["region_id"]
isOneToOne: false
      referencedRelation: "regional_groups"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "ad_reservations_state_id_fkey"
      columns: ["state_id"]
isOneToOne: false
      referencedRelation: "states"
      referencedColumns: ["id"]
    }
                  ]
                },"ad_size_requirements": {
                  Row: {
                    "ad_size": Database["public"]['Enums']["ad_size"],"height_px": number,"updated_at": string,"updated_by": string,"width_px": number
                  }
                  ComputedFields: never
                  Insert: {
                    "ad_size": Database["public"]['Enums']["ad_size"],"height_px": number,"updated_at"?: string,"updated_by": string,"width_px": number
                  }
                  Update: {
                    "ad_size"?: Database["public"]['Enums']["ad_size"],"height_px"?: number,"updated_at"?: string,"updated_by"?: string,"width_px"?: number
                  }
                  Relationships: [

                  ]
                },"ad_slots": {
                  Row: {
                    "ad_size": Database["public"]['Enums']["ad_size"],"allocated_at": string | null,"created_at": string,"current_ad_id": string | null,"id": string,"is_nationwide": boolean,"placement_type": Database["public"]['Enums']["ad_placement_type"],"region_id": string | null,"rotation_expires_at": string | null,"rotation_strategy": Database["public"]['Enums']["ad_rotation_strategy"],"slot_number": number,"state_id": number | null,"updated_at": string
                  }
                  ComputedFields: never
                  Insert: {
                    "ad_size": Database["public"]['Enums']["ad_size"],"allocated_at"?: string | null,"created_at"?: string,"current_ad_id"?: string | null,"id"?: string,"is_nationwide"?: boolean,"placement_type": Database["public"]['Enums']["ad_placement_type"],"region_id"?: string | null,"rotation_expires_at"?: string | null,"rotation_strategy": Database["public"]['Enums']["ad_rotation_strategy"],"slot_number": number,"state_id"?: number | null,"updated_at"?: string
                  }
                  Update: {
                    "ad_size"?: Database["public"]['Enums']["ad_size"],"allocated_at"?: string | null,"created_at"?: string,"current_ad_id"?: string | null,"id"?: string,"is_nationwide"?: boolean,"placement_type"?: Database["public"]['Enums']["ad_placement_type"],"region_id"?: string | null,"rotation_expires_at"?: string | null,"rotation_strategy"?: Database["public"]['Enums']["ad_rotation_strategy"],"slot_number"?: number,"state_id"?: number | null,"updated_at"?: string
                  }
                  Relationships: [
                    {
      foreignKeyName: "ad_slots_region_id_fkey"
      columns: ["region_id"]
isOneToOne: false
      referencedRelation: "regional_groups"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "ad_slots_state_id_fkey"
      columns: ["state_id"]
isOneToOne: false
      referencedRelation: "states"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "fk_ad_slots_current_ad"
      columns: ["current_ad_id"]
isOneToOne: false
      referencedRelation: "advertisements"
      referencedColumns: ["id"]
    }
                  ]
                },"ad_subscription_periods": {
                  Row: {
                    "consent_event_id": string | null,"discount_basis_points": number | null,"period_number": number,"purchase_id": string,"subscription_id": string
                  }
                  ComputedFields: never
                  Insert: {
                    "consent_event_id"?: string | null,"discount_basis_points"?: number | null,"period_number": number,"purchase_id": string,"subscription_id": string
                  }
                  Update: {
                    "consent_event_id"?: string | null,"discount_basis_points"?: number | null,"period_number"?: number,"purchase_id"?: string,"subscription_id"?: string
                  }
                  Relationships: [
                    {
      foreignKeyName: "ad_periods_consent_event_fk"
      columns: ["consent_event_id","subscription_id"]
isOneToOne: false
      referencedRelation: "ad_recurring_consent_events"
      referencedColumns: ["id","subscription_id"]
    },{
      foreignKeyName: "ad_subscription_periods_purchase_id_fkey"
      columns: ["purchase_id"]
isOneToOne: true
      referencedRelation: "ad_purchases"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "ad_subscription_periods_subscription_id_fkey"
      columns: ["subscription_id"]
isOneToOne: false
      referencedRelation: "ad_subscriptions"
      referencedColumns: ["id"]
    }
                  ]
                },"ad_subscriptions": {
                  Row: {
                    "ad_id": string,"auto_renew": boolean,"cadence": string,"cancelled_at": string | null,"created_at": string,"id": string,"owner_id": string,"paid_through": string | null,"plan_id": string,"recurring_consent_amount_cents": number | null,"recurring_consent_at": string | null,"recurring_consent_event_id": string | null,"recurring_consent_version": string | null,"state": string
                  }
                  ComputedFields: never
                  Insert: {
                    "ad_id": string,"auto_renew"?: boolean,"cadence": string,"cancelled_at"?: string | null,"created_at"?: string,"id"?: string,"owner_id": string,"paid_through"?: string | null,"plan_id": string,"recurring_consent_amount_cents"?: number | null,"recurring_consent_at"?: string | null,"recurring_consent_event_id"?: string | null,"recurring_consent_version"?: string | null,"state"?: string
                  }
                  Update: {
                    "ad_id"?: string,"auto_renew"?: boolean,"cadence"?: string,"cancelled_at"?: string | null,"created_at"?: string,"id"?: string,"owner_id"?: string,"paid_through"?: string | null,"plan_id"?: string,"recurring_consent_amount_cents"?: number | null,"recurring_consent_at"?: string | null,"recurring_consent_event_id"?: string | null,"recurring_consent_version"?: string | null,"state"?: string
                  }
                  Relationships: [
                    {
      foreignKeyName: "ad_subscriptions_ad_id_fkey"
      columns: ["ad_id"]
isOneToOne: false
      referencedRelation: "advertisements"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "ad_subscriptions_consent_event_fk"
      columns: ["recurring_consent_event_id","id"]
isOneToOne: false
      referencedRelation: "ad_recurring_consent_events"
      referencedColumns: ["id","subscription_id"]
    },{
      foreignKeyName: "ad_subscriptions_plan_id_fkey"
      columns: ["plan_id"]
isOneToOne: false
      referencedRelation: "pricing_plans"
      referencedColumns: ["id"]
    }
                  ]
                },"admin_customer_lifecycle_notification_events": {
                  Row: {
                    "created_at": string,"customer_user_id": string,"event_key": string
                  }
                  ComputedFields: never
                  Insert: {
                    "created_at"?: string,"customer_user_id": string,"event_key": string
                  }
                  Update: {
                    "created_at"?: string,"customer_user_id"?: string,"event_key"?: string
                  }
                  Relationships: [

                  ]
                },"admin_customer_lifecycle_snapshots": {
                  Row: {
                    "content_status_before": Database["public"]['Enums']["content_status"] | null,"record_type": string,"resource_id": string,"suspension_id": string,"was_active": boolean | null
                  }
                  ComputedFields: never
                  Insert: {
                    "content_status_before"?: Database["public"]['Enums']["content_status"] | null,"record_type": string,"resource_id": string,"suspension_id": string,"was_active"?: boolean | null
                  }
                  Update: {
                    "content_status_before"?: Database["public"]['Enums']["content_status"] | null,"record_type"?: string,"resource_id"?: string,"suspension_id"?: string,"was_active"?: boolean | null
                  }
                  Relationships: [
                    {
      foreignKeyName: "admin_customer_lifecycle_snapshots_suspension_id_fkey"
      columns: ["suspension_id"]
isOneToOne: false
      referencedRelation: "admin_customer_lifecycle_suspensions"
      referencedColumns: ["id"]
    }
                  ]
                },"admin_customer_lifecycle_suspensions": {
                  Row: {
                    "content_status_before": Database["public"]['Enums']["content_status"] | null,"created_at": string,"created_by": string,"customer_user_id": string,"id": string,"reason": string,"release_reason": string | null,"released_at": string | null,"released_by": string | null,"resource_id": string,"resource_type": string,"serious_violation": boolean
                  }
                  ComputedFields: never
                  Insert: {
                    "content_status_before"?: Database["public"]['Enums']["content_status"] | null,"created_at"?: string,"created_by": string,"customer_user_id": string,"id"?: string,"reason": string,"release_reason"?: string | null,"released_at"?: string | null,"released_by"?: string | null,"resource_id": string,"resource_type": string,"serious_violation"?: boolean
                  }
                  Update: {
                    "content_status_before"?: Database["public"]['Enums']["content_status"] | null,"created_at"?: string,"created_by"?: string,"customer_user_id"?: string,"id"?: string,"reason"?: string,"release_reason"?: string | null,"released_at"?: string | null,"released_by"?: string | null,"resource_id"?: string,"resource_type"?: string,"serious_violation"?: boolean
                  }
                  Relationships: [

                  ]
                },"admin_customer_payment_reconciliation": {
                  Row: {
                    "customer_user_id": string,"flag_type": string,"flagged_at": string,"flagged_by": string | null,"id": string,"payment_attempt_id": string,"reason": string,"resolution_note": string | null,"resolved_at": string | null,"resolved_by": string | null
                  }
                  ComputedFields: never
                  Insert: {
                    "customer_user_id": string,"flag_type": string,"flagged_at"?: string,"flagged_by"?: string | null,"id"?: string,"payment_attempt_id": string,"reason": string,"resolution_note"?: string | null,"resolved_at"?: string | null,"resolved_by"?: string | null
                  }
                  Update: {
                    "customer_user_id"?: string,"flag_type"?: string,"flagged_at"?: string,"flagged_by"?: string | null,"id"?: string,"payment_attempt_id"?: string,"reason"?: string,"resolution_note"?: string | null,"resolved_at"?: string | null,"resolved_by"?: string | null
                  }
                  Relationships: [
                    {
      foreignKeyName: "admin_customer_payment_reconciliation_payment_attempt_id_fkey"
      columns: ["payment_attempt_id"]
isOneToOne: false
      referencedRelation: "ad_payment_attempts"
      referencedColumns: ["id"]
    }
                  ]
                },"admin_customer_support_sessions": {
                  Row: {
                    "admin_user_id": string,"customer_user_id": string,"ended_at": string | null,"id": string,"reason": string,"started_at": string
                  }
                  ComputedFields: never
                  Insert: {
                    "admin_user_id": string,"customer_user_id": string,"ended_at"?: string | null,"id"?: string,"reason": string,"started_at"?: string
                  }
                  Update: {
                    "admin_user_id"?: string,"customer_user_id"?: string,"ended_at"?: string | null,"id"?: string,"reason"?: string,"started_at"?: string
                  }
                  Relationships: [

                  ]
                },"advertisements": {
                  Row: {
                    "ad_size": Database["public"]['Enums']["ad_size"],"business_id": string | null,"category_id": string | null,"content": string | null,"content_status": Database["public"]['Enums']["content_status"],"created_at": string,"id": string,"image_url": string | null,"is_nationwide": boolean,"landing_url": string | null,"owner_id": string,"placement_type": Database["public"]['Enums']["ad_placement_type"],"published_at": string | null,"region_id": string | null,"rotation_interval_seconds": number | null,"rotation_strategy": Database["public"]['Enums']["ad_rotation_strategy"],"state_id": number | null,"suspended_at": string | null,"title": string,"updated_at": string
                  }
                  ComputedFields: never
                  Insert: {
                    "ad_size": Database["public"]['Enums']["ad_size"],"business_id"?: string | null,"category_id"?: string | null,"content"?: string | null,"content_status"?: Database["public"]['Enums']["content_status"],"created_at"?: string,"id"?: string,"image_url"?: string | null,"is_nationwide"?: boolean,"landing_url"?: string | null,"owner_id": string,"placement_type": Database["public"]['Enums']["ad_placement_type"],"published_at"?: string | null,"region_id"?: string | null,"rotation_interval_seconds"?: number | null,"rotation_strategy"?: Database["public"]['Enums']["ad_rotation_strategy"],"state_id"?: number | null,"suspended_at"?: string | null,"title": string,"updated_at"?: string
                  }
                  Update: {
                    "ad_size"?: Database["public"]['Enums']["ad_size"],"business_id"?: string | null,"category_id"?: string | null,"content"?: string | null,"content_status"?: Database["public"]['Enums']["content_status"],"created_at"?: string,"id"?: string,"image_url"?: string | null,"is_nationwide"?: boolean,"landing_url"?: string | null,"owner_id"?: string,"placement_type"?: Database["public"]['Enums']["ad_placement_type"],"published_at"?: string | null,"region_id"?: string | null,"rotation_interval_seconds"?: number | null,"rotation_strategy"?: Database["public"]['Enums']["ad_rotation_strategy"],"state_id"?: number | null,"suspended_at"?: string | null,"title"?: string,"updated_at"?: string
                  }
                  Relationships: [
                    {
      foreignKeyName: "advertisements_business_id_fkey"
      columns: ["business_id"]
isOneToOne: false
      referencedRelation: "businesses"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "advertisements_category_id_fkey"
      columns: ["category_id"]
isOneToOne: false
      referencedRelation: "categories"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "advertisements_region_id_fkey"
      columns: ["region_id"]
isOneToOne: false
      referencedRelation: "regional_groups"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "advertisements_state_id_fkey"
      columns: ["state_id"]
isOneToOne: false
      referencedRelation: "states"
      referencedColumns: ["id"]
    }
                  ]
                },"agreement_documents": {
                  Row: {
                    "body": string,"id": string,"kind": string,"published_at": string,"published_by": string,"version": string
                  }
                  ComputedFields: never
                  Insert: {
                    "body": string,"id"?: string,"kind": string,"published_at"?: string,"published_by": string,"version": string
                  }
                  Update: {
                    "body"?: string,"id"?: string,"kind"?: string,"published_at"?: string,"published_by"?: string,"version"?: string
                  }
                  Relationships: [

                  ]
                },"audit_logs": {
                  Row: {
                    "action": string,"actor_user_id": string | null,"admin_user_id": string | null,"created_at": string,"details": Json | null,"id": string,"reason": string | null,"resource_id": string | null,"resource_type": string
                  }
                  ComputedFields: never
                  Insert: {
                    "action": string,"actor_user_id"?: string | null,"admin_user_id"?: string | null,"created_at"?: string,"details"?: Json | null,"id"?: string,"reason"?: string | null,"resource_id"?: string | null,"resource_type": string
                  }
                  Update: {
                    "action"?: string,"actor_user_id"?: string | null,"admin_user_id"?: string | null,"created_at"?: string,"details"?: Json | null,"id"?: string,"reason"?: string | null,"resource_id"?: string | null,"resource_type"?: string
                  }
                  Relationships: [

                  ]
                },"business_categories": {
                  Row: {
                    "business_id": string,"category_id": string,"id": string
                  }
                  ComputedFields: never
                  Insert: {
                    "business_id": string,"category_id": string,"id"?: string
                  }
                  Update: {
                    "business_id"?: string,"category_id"?: string,"id"?: string
                  }
                  Relationships: [
                    {
      foreignKeyName: "business_categories_business_id_fkey"
      columns: ["business_id"]
isOneToOne: false
      referencedRelation: "businesses"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "business_categories_category_id_fkey"
      columns: ["category_id"]
isOneToOne: false
      referencedRelation: "categories"
      referencedColumns: ["id"]
    }
                  ]
                },"business_listings": {
                  Row: {
                    "business_id": string,"content_status": Database["public"]['Enums']["content_status"],"created_at": string,"id": string,"published_at": string | null,"tier": Database["public"]['Enums']["listing_tier"],"updated_at": string,"upgraded_at": string | null
                  }
                  ComputedFields: never
                  Insert: {
                    "business_id": string,"content_status"?: Database["public"]['Enums']["content_status"],"created_at"?: string,"id"?: string,"published_at"?: string | null,"tier"?: Database["public"]['Enums']["listing_tier"],"updated_at"?: string,"upgraded_at"?: string | null
                  }
                  Update: {
                    "business_id"?: string,"content_status"?: Database["public"]['Enums']["content_status"],"created_at"?: string,"id"?: string,"published_at"?: string | null,"tier"?: Database["public"]['Enums']["listing_tier"],"updated_at"?: string,"upgraded_at"?: string | null
                  }
                  Relationships: [
                    {
      foreignKeyName: "business_listings_business_id_fkey"
      columns: ["business_id"]
isOneToOne: true
      referencedRelation: "businesses"
      referencedColumns: ["id"]
    }
                  ]
                },"businesses": {
                  Row: {
                    "city_id": string | null,"content_status": Database["public"]['Enums']["content_status"],"created_at": string,"description": string | null,"email": string | null,"established_year": number | null,"id": string,"logo_url": string | null,"name": string,"owner_id": string,"phone": string | null,"published_at": string | null,"state_id": number | null,"street_address": string | null,"suspended_at": string | null,"updated_at": string,"website_url": string | null,"zip_code": string | null
                  }
                  ComputedFields: never
                  Insert: {
                    "city_id"?: string | null,"content_status"?: Database["public"]['Enums']["content_status"],"created_at"?: string,"description"?: string | null,"email"?: string | null,"established_year"?: number | null,"id"?: string,"logo_url"?: string | null,"name": string,"owner_id": string,"phone"?: string | null,"published_at"?: string | null,"state_id"?: number | null,"street_address"?: string | null,"suspended_at"?: string | null,"updated_at"?: string,"website_url"?: string | null,"zip_code"?: string | null
                  }
                  Update: {
                    "city_id"?: string | null,"content_status"?: Database["public"]['Enums']["content_status"],"created_at"?: string,"description"?: string | null,"email"?: string | null,"established_year"?: number | null,"id"?: string,"logo_url"?: string | null,"name"?: string,"owner_id"?: string,"phone"?: string | null,"published_at"?: string | null,"state_id"?: number | null,"street_address"?: string | null,"suspended_at"?: string | null,"updated_at"?: string,"website_url"?: string | null,"zip_code"?: string | null
                  }
                  Relationships: [
                    {
      foreignKeyName: "businesses_city_id_fkey"
      columns: ["city_id"]
isOneToOne: false
      referencedRelation: "cities"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "businesses_state_id_fkey"
      columns: ["state_id"]
isOneToOne: false
      referencedRelation: "states"
      referencedColumns: ["id"]
    }
                  ]
                },"categories": {
                  Row: {
                    "created_at": string,"description": string | null,"id": string,"name": string,"slug": string,"sort_order": number
                  }
                  ComputedFields: never
                  Insert: {
                    "created_at"?: string,"description"?: string | null,"id"?: string,"name": string,"slug": string,"sort_order"?: number
                  }
                  Update: {
                    "created_at"?: string,"description"?: string | null,"id"?: string,"name"?: string,"slug"?: string,"sort_order"?: number
                  }
                  Relationships: [

                  ]
                },"cities": {
                  Row: {
                    "created_at": string,"id": string,"name": string,"state_id": number
                  }
                  ComputedFields: never
                  Insert: {
                    "created_at"?: string,"id"?: string,"name": string,"state_id": number
                  }
                  Update: {
                    "created_at"?: string,"id"?: string,"name"?: string,"state_id"?: number
                  }
                  Relationships: [
                    {
      foreignKeyName: "cities_state_id_fkey"
      columns: ["state_id"]
isOneToOne: false
      referencedRelation: "states"
      referencedColumns: ["id"]
    }
                  ]
                },"complimentary_ad_grants": {
                  Row: {
                    "ad_id": string,"ad_size": Database["public"]['Enums']["ad_size"],"cancellation_reason": string | null,"cancelled_at": string | null,"category_id": string | null,"coverage": string,"covered_states": (number)[] | null,"created_at": string,"expired_at": string | null,"expires_at": string,"granted_by": string,"id": string,"lane": number,"owner_id": string,"page": string,"position_id": number,"position_type": string,"reason": string,"region_id": string | null,"starts_at": string,"state_id": number | null,"status": string,"strategy": Database["public"]['Enums']["ad_rotation_strategy"]
                  }
                  ComputedFields: never
                  Insert: {
                    "ad_id": string,"ad_size": Database["public"]['Enums']["ad_size"],"cancellation_reason"?: string | null,"cancelled_at"?: string | null,"category_id"?: string | null,"coverage": string,"covered_states"?: (number)[] | null,"created_at"?: string,"expired_at"?: string | null,"expires_at": string,"granted_by": string,"id"?: string,"lane": number,"owner_id": string,"page": string,"position_id": number,"position_type": string,"reason": string,"region_id"?: string | null,"starts_at": string,"state_id"?: number | null,"status"?: string,"strategy": Database["public"]['Enums']["ad_rotation_strategy"]
                  }
                  Update: {
                    "ad_id"?: string,"ad_size"?: Database["public"]['Enums']["ad_size"],"cancellation_reason"?: string | null,"cancelled_at"?: string | null,"category_id"?: string | null,"coverage"?: string,"covered_states"?: (number)[] | null,"created_at"?: string,"expired_at"?: string | null,"expires_at"?: string,"granted_by"?: string,"id"?: string,"lane"?: number,"owner_id"?: string,"page"?: string,"position_id"?: number,"position_type"?: string,"reason"?: string,"region_id"?: string | null,"starts_at"?: string,"state_id"?: number | null,"status"?: string,"strategy"?: Database["public"]['Enums']["ad_rotation_strategy"]
                  }
                  Relationships: [
                    {
      foreignKeyName: "complimentary_ad_grants_ad_id_fkey"
      columns: ["ad_id"]
isOneToOne: false
      referencedRelation: "advertisements"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "complimentary_ad_grants_category_id_fkey"
      columns: ["category_id"]
isOneToOne: false
      referencedRelation: "categories"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "complimentary_ad_grants_position_id_fkey"
      columns: ["position_id"]
isOneToOne: false
      referencedRelation: "ad_positions"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "complimentary_ad_grants_region_id_fkey"
      columns: ["region_id"]
isOneToOne: false
      referencedRelation: "regional_groups"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "complimentary_ad_grants_state_id_fkey"
      columns: ["state_id"]
isOneToOne: false
      referencedRelation: "states"
      referencedColumns: ["id"]
    }
                  ]
                },"customer_applications": {
                  Row: {
                    "business_description": string,"business_name": string,"category_id": string,"city": string,"created_at": string,"email": string,"full_name": string,"id": string,"invitation_state": string,"phone": string,"review_reason": string | null,"reviewed_at": string | null,"reviewed_by": string | null,"state_id": number,"status": string,"website": string | null
                  }
                  ComputedFields: never
                  Insert: {
                    "business_description": string,"business_name": string,"category_id": string,"city": string,"created_at"?: string,"email": string,"full_name": string,"id"?: string,"invitation_state"?: string,"phone": string,"review_reason"?: string | null,"reviewed_at"?: string | null,"reviewed_by"?: string | null,"state_id": number,"status"?: string,"website"?: string | null
                  }
                  Update: {
                    "business_description"?: string,"business_name"?: string,"category_id"?: string,"city"?: string,"created_at"?: string,"email"?: string,"full_name"?: string,"id"?: string,"invitation_state"?: string,"phone"?: string,"review_reason"?: string | null,"reviewed_at"?: string | null,"reviewed_by"?: string | null,"state_id"?: number,"status"?: string,"website"?: string | null
                  }
                  Relationships: [
                    {
      foreignKeyName: "customer_applications_category_id_fkey"
      columns: ["category_id"]
isOneToOne: false
      referencedRelation: "categories"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "customer_applications_state_id_fkey"
      columns: ["state_id"]
isOneToOne: false
      referencedRelation: "states"
      referencedColumns: ["id"]
    }
                  ]
                },"customer_notifications": {
                  Row: {
                    "created_at": string,"id": string,"is_read": boolean,"message": string,"notification_type": string,"read_at": string | null,"reason": string | null,"title": string,"user_id": string
                  }
                  ComputedFields: never
                  Insert: {
                    "created_at"?: string,"id"?: string,"is_read"?: boolean,"message": string,"notification_type": string,"read_at"?: string | null,"reason"?: string | null,"title": string,"user_id": string
                  }
                  Update: {
                    "created_at"?: string,"id"?: string,"is_read"?: boolean,"message"?: string,"notification_type"?: string,"read_at"?: string | null,"reason"?: string | null,"title"?: string,"user_id"?: string
                  }
                  Relationships: [

                  ]
                },"event_video_preparations": {
                  Row: {
                    "created_at": string,"event_id": string,"object_key": string
                  }
                  ComputedFields: never
                  Insert: {
                    "created_at"?: string,"event_id": string,"object_key": string
                  }
                  Update: {
                    "created_at"?: string,"event_id"?: string,"object_key"?: string
                  }
                  Relationships: [
                    {
      foreignKeyName: "event_video_preparations_event_id_fkey"
      columns: ["event_id"]
isOneToOne: true
      referencedRelation: "events"
      referencedColumns: ["id"]
    }
                  ]
                },"events": {
                  Row: {
                    "business_id": string | null,"city_id": string | null,"content_status": Database["public"]['Enums']["content_status"],"created_at": string,"description": string | null,"end_date": string | null,"end_time": string | null,"ends_at": string | null,"event_timezone": string,"id": string,"image_url": string | null,"is_nationwide": boolean,"owner_id": string,"published_at": string | null,"region_id": string | null,"sold_out": boolean,"start_date": string,"start_time": string | null,"state_id": number | null,"street_address": string | null,"suspended_at": string | null,"ticket_url": string | null,"title": string,"updated_at": string,"venue_name": string | null,"zip_code": string | null
                  }
                  ComputedFields: never
                  Insert: {
                    "business_id"?: string | null,"city_id"?: string | null,"content_status"?: Database["public"]['Enums']["content_status"],"created_at"?: string,"description"?: string | null,"end_date"?: string | null,"end_time"?: string | null,"ends_at"?: never,"event_timezone"?: string,"id"?: string,"image_url"?: string | null,"is_nationwide"?: boolean,"owner_id": string,"published_at"?: string | null,"region_id"?: string | null,"sold_out"?: boolean,"start_date": string,"start_time"?: string | null,"state_id"?: number | null,"street_address"?: string | null,"suspended_at"?: string | null,"ticket_url"?: string | null,"title": string,"updated_at"?: string,"venue_name"?: string | null,"zip_code"?: string | null
                  }
                  Update: {
                    "business_id"?: string | null,"city_id"?: string | null,"content_status"?: Database["public"]['Enums']["content_status"],"created_at"?: string,"description"?: string | null,"end_date"?: string | null,"end_time"?: string | null,"ends_at"?: never,"event_timezone"?: string,"id"?: string,"image_url"?: string | null,"is_nationwide"?: boolean,"owner_id"?: string,"published_at"?: string | null,"region_id"?: string | null,"sold_out"?: boolean,"start_date"?: string,"start_time"?: string | null,"state_id"?: number | null,"street_address"?: string | null,"suspended_at"?: string | null,"ticket_url"?: string | null,"title"?: string,"updated_at"?: string,"venue_name"?: string | null,"zip_code"?: string | null
                  }
                  Relationships: [
                    {
      foreignKeyName: "events_business_id_fkey"
      columns: ["business_id"]
isOneToOne: false
      referencedRelation: "businesses"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "events_city_id_fkey"
      columns: ["city_id"]
isOneToOne: false
      referencedRelation: "cities"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "events_region_id_fkey"
      columns: ["region_id"]
isOneToOne: false
      referencedRelation: "regional_groups"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "events_state_id_fkey"
      columns: ["state_id"]
isOneToOne: false
      referencedRelation: "states"
      referencedColumns: ["id"]
    }
                  ]
                },"listing_purchases": {
                  Row: {
                    "business_id": string,"created_at": string,"expires_at": string | null,"id": string,"is_active": boolean,"owner_id": string,"payment_intent_id": string | null,"payment_verified": boolean,"payment_verified_at": string | null,"payment_verified_idempotency_key": string | null,"plan_id": string,"price_cents_paid": number,"starts_at": string
                  }
                  ComputedFields: never
                  Insert: {
                    "business_id": string,"created_at"?: string,"expires_at"?: string | null,"id"?: string,"is_active"?: boolean,"owner_id": string,"payment_intent_id"?: string | null,"payment_verified"?: boolean,"payment_verified_at"?: string | null,"payment_verified_idempotency_key"?: string | null,"plan_id": string,"price_cents_paid": number,"starts_at"?: string
                  }
                  Update: {
                    "business_id"?: string,"created_at"?: string,"expires_at"?: string | null,"id"?: string,"is_active"?: boolean,"owner_id"?: string,"payment_intent_id"?: string | null,"payment_verified"?: boolean,"payment_verified_at"?: string | null,"payment_verified_idempotency_key"?: string | null,"plan_id"?: string,"price_cents_paid"?: number,"starts_at"?: string
                  }
                  Relationships: [
                    {
      foreignKeyName: "listing_purchases_business_id_fkey"
      columns: ["business_id"]
isOneToOne: false
      referencedRelation: "businesses"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "listing_purchases_plan_id_fkey"
      columns: ["plan_id"]
isOneToOne: false
      referencedRelation: "pricing_plans"
      referencedColumns: ["id"]
    }
                  ]
                },"pricing": {
                  Row: {
                    "created_at": string,"id": string,"plan_id": string,"price_cents": number,"valid_from": string,"valid_until": string | null
                  }
                  ComputedFields: never
                  Insert: {
                    "created_at"?: string,"id"?: string,"plan_id": string,"price_cents": number,"valid_from"?: string,"valid_until"?: string | null
                  }
                  Update: {
                    "created_at"?: string,"id"?: string,"plan_id"?: string,"price_cents"?: number,"valid_from"?: string,"valid_until"?: string | null
                  }
                  Relationships: [
                    {
      foreignKeyName: "pricing_plan_id_fkey"
      columns: ["plan_id"]
isOneToOne: false
      referencedRelation: "pricing_plans"
      referencedColumns: ["id"]
    }
                  ]
                },"pricing_plans": {
                  Row: {
                    "billing_model": string,"billing_period": number | null,"created_at": string,"description": string | null,"id": string,"is_purchasable": boolean,"name": string,"product_type_id": string
                  }
                  ComputedFields: never
                  Insert: {
                    "billing_model"?: string,"billing_period"?: number | null,"created_at"?: string,"description"?: string | null,"id"?: string,"is_purchasable"?: boolean,"name": string,"product_type_id": string
                  }
                  Update: {
                    "billing_model"?: string,"billing_period"?: number | null,"created_at"?: string,"description"?: string | null,"id"?: string,"is_purchasable"?: boolean,"name"?: string,"product_type_id"?: string
                  }
                  Relationships: [
                    {
      foreignKeyName: "pricing_plans_product_type_id_fkey"
      columns: ["product_type_id"]
isOneToOne: false
      referencedRelation: "product_types"
      referencedColumns: ["id"]
    }
                  ]
                },"product_types": {
                  Row: {
                    "created_at": string,"description": string | null,"id": string,"name": string
                  }
                  ComputedFields: never
                  Insert: {
                    "created_at"?: string,"description"?: string | null,"id"?: string,"name": string
                  }
                  Update: {
                    "created_at"?: string,"description"?: string | null,"id"?: string,"name"?: string
                  }
                  Relationships: [

                  ]
                },"profiles": {
                  Row: {
                    "account_status": Database["public"]['Enums']["account_status"],"avatar_url": string | null,"created_at": string,"deletion_confirmed_at": string | null,"deletion_reason": string | null,"deletion_requested_at": string | null,"deletion_state": Database["public"]['Enums']["deletion_state"] | null,"full_name": string | null,"id": string,"phone": string | null,"role": Database["public"]['Enums']["user_role"],"updated_at": string
                  }
                  ComputedFields: never
                  Insert: {
                    "account_status"?: Database["public"]['Enums']["account_status"],"avatar_url"?: string | null,"created_at"?: string,"deletion_confirmed_at"?: string | null,"deletion_reason"?: string | null,"deletion_requested_at"?: string | null,"deletion_state"?: Database["public"]['Enums']["deletion_state"] | null,"full_name"?: string | null,"id": string,"phone"?: string | null,"role"?: Database["public"]['Enums']["user_role"],"updated_at"?: string
                  }
                  Update: {
                    "account_status"?: Database["public"]['Enums']["account_status"],"avatar_url"?: string | null,"created_at"?: string,"deletion_confirmed_at"?: string | null,"deletion_reason"?: string | null,"deletion_requested_at"?: string | null,"deletion_state"?: Database["public"]['Enums']["deletion_state"] | null,"full_name"?: string | null,"id"?: string,"phone"?: string | null,"role"?: Database["public"]['Enums']["user_role"],"updated_at"?: string
                  }
                  Relationships: [

                  ]
                },"regional_group_states": {
                  Row: {
                    "id": string,"region_id": string,"state_id": number
                  }
                  ComputedFields: never
                  Insert: {
                    "id"?: string,"region_id": string,"state_id": number
                  }
                  Update: {
                    "id"?: string,"region_id"?: string,"state_id"?: number
                  }
                  Relationships: [
                    {
      foreignKeyName: "regional_group_states_region_id_fkey"
      columns: ["region_id"]
isOneToOne: false
      referencedRelation: "regional_groups"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "regional_group_states_state_id_fkey"
      columns: ["state_id"]
isOneToOne: false
      referencedRelation: "states"
      referencedColumns: ["id"]
    }
                  ]
                },"regional_groups": {
                  Row: {
                    "created_at": string,"description": string | null,"id": string,"name": string
                  }
                  ComputedFields: never
                  Insert: {
                    "created_at"?: string,"description"?: string | null,"id"?: string,"name": string
                  }
                  Update: {
                    "created_at"?: string,"description"?: string | null,"id"?: string,"name"?: string
                  }
                  Relationships: [

                  ]
                },"states": {
                  Row: {
                    "code": string,"created_at": string,"id": number,"name": string
                  }
                  ComputedFields: never
                  Insert: {
                    "code": string,"created_at"?: string,"id": number,"name": string
                  }
                  Update: {
                    "code"?: string,"created_at"?: string,"id"?: number,"name"?: string
                  }
                  Relationships: [

                  ]
                }
          }
          Views: {
            [_ in never]: never
          }
          Functions: {
            "activate_invited_customer":
{ Args: { "p_agreed": boolean,"p_customer_agreement": string,"p_privacy_policy": string,"p_terms_of_service": string }; Returns: undefined
                           },
"admin_attach_customer_ad_draft_image":
{ Args: { "p_ad_id": string,"p_support_session_id": string }; Returns: string
                           },
"admin_attach_customer_business_logo":
{ Args: { "p_business_id": string,"p_storage_path": string,"p_support_session_id": string }; Returns: undefined
                           },
"admin_attach_customer_event_image":
{ Args: { "p_event_id": string,"p_storage_path": string,"p_support_session_id": string }; Returns: undefined
                           },
"admin_configure_ad_position":
{ Args: { "p_ad_size": Database["public"]['Enums']["ad_size"],"p_enabled": boolean,"p_position_id": number,"p_reason": string }; Returns: undefined
                           },
"admin_end_customer_support":
{ Args: { "p_support_session_id": string }; Returns: undefined
                           },
"admin_flag_customer_payment":
{ Args: { "p_flag_type": string,"p_payment_attempt_id": string,"p_reason": string }; Returns: string
                           },
"admin_get_customer_account":
{ Args: { "p_customer_id": string }; Returns: {
              "account_status": string,"created_at": string,"customer_user_id": string,"deletion_state": string,"email": string,"full_name": string,"phone": string
            }[]
                           },
"admin_get_customer_lifecycle_history":
{ Args: { "p_customer_id": string }; Returns: {
              "action": string,"created_at": string,"details": Json,"reason": string,"record_id": string,"record_kind": string,"released_at": string,"resource_id": string,"resource_type": string
            }[]
                           },
"admin_get_customer_payment_reconciliation":
{ Args: { "p_customer_id": string }; Returns: {
              "amount_cents": number,"completed_at": string,"created_at": string,"currency": string,"flag_id": string,"flag_reason": string,"flag_type": string,"flagged_at": string,"operation": string,"payment_attempt_id": string,"payment_status": string,"resolution_note": string,"resolved_at": string
            }[]
                           },
"admin_get_customer_support":
{ Args: { "p_support_session_id": string }; Returns: {
              "account_status": string,"admin_full_name": string,"admin_user_id": string,"can_manage": boolean,"customer_email": string,"customer_full_name": string,"customer_phone": string,"customer_user_id": string,"deletion_state": string,"expires_at": string,"reason": string,"support_session_id": string
            }[]
                           },
"admin_grant_complimentary_advertising":
{ Args: { "p_ad_id": string,"p_expires_at": string,"p_position_id": number,"p_reason": string,"p_starts_at": string }; Returns: Json
                           },
"admin_reactivate_customer_account":
{ Args: { "p_customer_user_id": string,"p_reason": string }; Returns: Json
                           },
"admin_reactivate_customer_content":
{ Args: { "p_reason": string,"p_resource_id": string,"p_resource_type": string }; Returns: Json
                           },
"admin_resolve_customer_payment_flag":
{ Args: { "p_flag_id": string,"p_resolution_note": string }; Returns: undefined
                           },
"admin_save_customer_ad_draft":
{ Args: { "p_ad_id": string,"p_category_id": string,"p_content": string,"p_landing_url": string,"p_plan_id": string,"p_position_id": number,"p_region_id": string,"p_state_id": number,"p_support_session_id": string,"p_target_coverage": string,"p_title": string }; Returns: string
                           },
"admin_save_customer_business":
{ Args: { "p_business_id": string,"p_category_ids": (string)[],"p_city_id": string,"p_description": string,"p_email": string,"p_name": string,"p_phone": string,"p_publish": boolean,"p_state_id": number,"p_street_address": string,"p_support_session_id": string,"p_website_url": string,"p_zip_code": string }; Returns: string
                           },
"admin_save_customer_event":
{ Args: { "p_city_id": string,"p_description": string,"p_end_date": string,"p_end_time": string,"p_event_id": string,"p_event_timezone": string,"p_publish": boolean,"p_sold_out": boolean,"p_start_date": string,"p_start_time": string,"p_state_id": number,"p_street_address": string,"p_support_session_id": string,"p_ticket_url": string,"p_title": string,"p_venue_name": string,"p_zip_code": string }; Returns: string
                           },
"admin_search_customer_accounts":
{ Args: { "p_query": string }; Returns: {
              "account_status": string,"created_at": string,"customer_user_id": string,"deletion_state": string,"email": string,"full_name": string
            }[]
                           },
"admin_set_ad_size_requirement":
{ Args: { "p_ad_size": Database["public"]['Enums']["ad_size"],"p_height_px": number,"p_reason": string,"p_width_px": number }; Returns: undefined
                           },
"admin_set_advertising_annual_discount":
{ Args: { "p_discount_basis_points": number,"p_reason": string }; Returns: undefined
                           },
"admin_set_advertising_monthly_price":
{ Args: { "p_ad_size": Database["public"]['Enums']["ad_size"],"p_coverage": string,"p_page": string,"p_position_type": string,"p_price_cents": number,"p_reason": string,"p_strategy": Database["public"]['Enums']["ad_rotation_strategy"] }; Returns: string
                           },
"admin_start_customer_support":
{ Args: { "p_customer_id": string,"p_reason": string }; Returns: string
                           },
"admin_suspend_customer_account":
{ Args: { "p_customer_user_id": string,"p_reason": string,"p_serious_violation"?: boolean }; Returns: Json
                           },
"admin_suspend_customer_content":
{ Args: { "p_reason": string,"p_resource_id": string,"p_resource_type": string }; Returns: Json
                           },
"attach_customer_ad_image":
{ Args: { "p_ad_id": string }; Returns: string
                           },
"cancel_ad_reservation":
{ Args: { "p_reservation_id": string }; Returns: undefined
                           },
"cancel_calendar_ad_subscription":
{ Args: { "p_subscription_id": string }; Returns: undefined
                           },
"cancel_calendar_ad_subscription_immediately":
{ Args: { "p_subscription_id": string }; Returns: Json
                           },
"claim_ad_renewal_charge":
{ Args: { "p_attempt_id": string }; Returns: boolean
                           },
"confirm_account_deletion":
{ Args: { "p_user_id": string }; Returns: Json
                           },
"current_agreements":
{ Args: Record<PropertyKey, never>; Returns: {
              "id": string,"kind": string,"version": string
            }[]
                           },
"customer_session_ready":
{ Args: Record<PropertyKey, never>; Returns: boolean
                           },
"expire_calendar_ad_subscriptions":
{ Args: Record<PropertyKey, never>; Returns: number
                           },
"finalize_ad_payment":
{ Args: { "p_amount_cents": number,"p_attempt_id": string,"p_card_brand": string,"p_card_last_four": string,"p_card_token": string,"p_currency": string,"p_customer_code": string,"p_invoice_number": string,"p_transaction_id": string,"p_transaction_status": string,"p_transaction_type": string }; Returns: Json
                           },
"flag_stale_ad_payment_attempts":
{ Args: Record<PropertyKey, never>; Returns: number
                           },
"get_active_subscription_for_ad":
{ Args: { "p_ad_id": string }; Returns: {
              "base_price_cents": number,"expires_at": string,"is_active": boolean,"owner_id": string,"payment_verified": boolean,"purchase_id": string
            }[]
                           },
"get_ad_renewal_quote":
{ Args: { "p_subscription_id": string }; Returns: Json
                           },
"get_calendar_ad_charge":
{ Args: { "p_purchase_id": string }; Returns: Json
                           },
"get_current_admin":
{ Args: Record<PropertyKey, never>; Returns: string
                           },
"get_customer_ad_annual_price":
{ Args: { "p_plan_id": string }; Returns: number
                           },
"get_customer_payment_history":
{ Args: Record<PropertyKey, never>; Returns: {
              "advertisement_title": string,"amount_cents": number,"attempt_id": string,"billing_period": string,"card_brand": string,"card_last_four": string,"completed_at": string,"created_at": string,"currency": string,"expires_at": string,"failure_code": string,"purchase_id": string,"starts_at": string,"status": string,"transaction_id": string
            }[]
                           },
"get_due_ad_renewals":
{ Args: Record<PropertyKey, never>; Returns: {
              "purchase_id": string,"subscription_id": string
            }[]
                           },
"get_visible_ad_positions":
{ Args: { "p_category_id": string,"p_page": string,"p_region_id"?: string,"p_state_id": number }; Returns: {
              "ad_id": string,"content": string,"image_url": string,"landing_url": string,"position_id": number,"position_number": number,"position_type": string,"title": string
            }[]
                           },
"invited_customer_eligible":
{ Args: Record<PropertyKey, never>; Returns: boolean
                           },
"process_customer_lifecycle_expirations":
{ Args: Record<PropertyKey, never>; Returns: Json
                           },
"publish_agreement":
{ Args: { "p_body": string,"p_kind": string,"p_version": string }; Returns: string
                           },
"record_customer_invitation_failure":
{ Args: { "p_application_id": string,"p_error_code": string,"p_nonce": string }; Returns: undefined
                           },
"request_account_deletion":
{ Args: { "p_user_id": string }; Returns: Json
                           },
"require_admin_access":
{ Args: Record<PropertyKey, never>; Returns: boolean
                           },
"reserve_ad_position":
{ Args: { "p_ad_id": string,"p_plan_id": string,"p_position_type": string }; Returns: string
                           },
"reserve_calendar_ad_renewal":
{ Args: { "p_subscription_id": string }; Returns: string
                           },
"review_customer_application":
{ Args: { "p_application_id": string,"p_decision": string,"p_reason": string }; Returns: undefined
                           },
"save_customer_ad":
{ Args: { "p_ad_id": string,"p_category_id": string,"p_content": string,"p_landing_url": string,"p_plan_id": string,"p_position_id": number,"p_region_id": string,"p_state_id": number,"p_target_coverage": string,"p_title": string }; Returns: string
                           },
"save_customer_business":
{ Args: { "p_business_id": string,"p_category_ids": (string)[],"p_city_id": string,"p_description": string,"p_email": string,"p_name": string,"p_phone": string,"p_publish": boolean,"p_state_id": number,"p_street_address": string,"p_website_url": string,"p_zip_code": string }; Returns: string
                           },
"save_customer_event":
{ Args: { "p_city_id": string,"p_description": string,"p_end_date": string,"p_end_time": string,"p_event_id": string,"p_event_timezone": string,"p_publish": boolean,"p_sold_out": boolean,"p_start_date": string,"p_start_time": string,"p_state_id": number,"p_street_address": string,"p_ticket_url": string,"p_title": string,"p_venue_name": string,"p_zip_code": string }; Returns: string
                           },
"set_ad_auto_renewal":
{ Args: { "p_amount_cents"?: number,"p_consent_version"?: string,"p_enabled": boolean,"p_subscription_id": string }; Returns: undefined
                           },
"set_customer_ad_status":
{ Args: { "p_ad_id": string,"p_status": Database["public"]['Enums']["content_status"] }; Returns: string
                           },
"start_calendar_ad_subscription":
{ Args: { "p_ad_id": string,"p_cadence": string,"p_plan_id": string,"p_position_type": string }; Returns: string
                           },
"start_complimentary_ad_conversion":
{ Args: { "p_cadence": string,"p_grant_id": string,"p_plan_id": string }; Returns: string
                           },
"start_customer_invitation":
{ Args: { "p_application_id": string }; Returns: Json
                           },
"stop_ad_auto_renewal":
{ Args: { "p_subscription_id": string }; Returns: undefined
                           },
"submit_customer_application":
{ Args: { "p_business_name": string,"p_category_id": string,"p_city": string,"p_description": string,"p_email": string,"p_full_name": string,"p_phone": string,"p_state_id": number,"p_website": string }; Returns: undefined
                           },
"suspend_advertisement":
{ Args: { "p_ad_id": string,"p_reason": string }; Returns: Json
                           },
"suspend_business":
{ Args: { "p_business_id": string,"p_reason": string }; Returns: Json
                           },
"suspend_customer_account":
{ Args: { "p_reason": string,"p_user_id": string }; Returns: Json
                           },
"verify_ad_purchase":
{ Args: { "p_idempotency_key": string,"p_purchase_id": string }; Returns: Json
                           },
"verify_listing_purchase":
{ Args: { "p_idempotency_key": string,"p_purchase_id": string }; Returns: Json
                           }
          }
          Enums: {
            "account_status": "active"|"suspended"|"deleted","ad_placement_type": "homepage"|"directory"|"category"|"events","ad_rotation_strategy": "fixed"|"rotating","ad_size": "small"|"medium"|"large","content_status": "draft"|"published"|"suspended","deletion_state": "requested"|"confirmed"|"processing"|"completed","listing_tier": "free"|"premium","user_role": "customer"|"administrator"
          }
          CompositeTypes: {
            [_ in never]: never
          }
        }
}

type DatabaseWithoutInternals = Omit<Database, '__InternalSupabase'>

type DefaultSchema = DatabaseWithoutInternals[Extract<keyof Database, "public">]

export type Tables<
  DefaultSchemaTableNameOrOptions extends
    | keyof (DefaultSchema["Tables"] & DefaultSchema["Views"])
    | { schema: keyof DatabaseWithoutInternals },
  TableName extends DefaultSchemaTableNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals
  }
    ? keyof (DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"] &
        DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Views"])
    : never = never
> = DefaultSchemaTableNameOrOptions extends { schema: keyof DatabaseWithoutInternals }
  ? (DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"] &
      DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Views"])[TableName] extends {
      Row: infer R
    }
    ? R
    : never
  : DefaultSchemaTableNameOrOptions extends keyof (DefaultSchema["Tables"] & DefaultSchema["Views"])
  ? (DefaultSchema["Tables"] & DefaultSchema["Views"])[DefaultSchemaTableNameOrOptions] extends {
      Row: infer R
    }
    ? R
    : never
  : never

export type TablesInsert<
  DefaultSchemaTableNameOrOptions extends
    | keyof DefaultSchema["Tables"]
    | { schema: keyof DatabaseWithoutInternals },
  TableName extends DefaultSchemaTableNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals
  }
    ? keyof DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"]
    : never = never
> = DefaultSchemaTableNameOrOptions extends { schema: keyof DatabaseWithoutInternals }
  ? DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"][TableName] extends {
      Insert: infer I
    }
    ? I
    : never
  : DefaultSchemaTableNameOrOptions extends keyof DefaultSchema["Tables"]
  ? DefaultSchema["Tables"][DefaultSchemaTableNameOrOptions] extends {
      Insert: infer I
    }
    ? I
    : never
  : never

export type TablesUpdate<
  DefaultSchemaTableNameOrOptions extends
    | keyof DefaultSchema["Tables"]
    | { schema: keyof DatabaseWithoutInternals },
  TableName extends DefaultSchemaTableNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals
  }
    ? keyof DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"]
    : never = never
> = DefaultSchemaTableNameOrOptions extends { schema: keyof DatabaseWithoutInternals }
  ? DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"][TableName] extends {
      Update: infer U
    }
    ? U
    : never
  : DefaultSchemaTableNameOrOptions extends keyof DefaultSchema["Tables"]
  ? DefaultSchema["Tables"][DefaultSchemaTableNameOrOptions] extends {
      Update: infer U
    }
    ? U
    : never
  : never

export type Enums<
  DefaultSchemaEnumNameOrOptions extends
    | keyof DefaultSchema["Enums"]
    | { schema: keyof DatabaseWithoutInternals },
  EnumName extends DefaultSchemaEnumNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals
  }
    ? keyof DatabaseWithoutInternals[DefaultSchemaEnumNameOrOptions["schema"]]["Enums"]
    : never = never
> = DefaultSchemaEnumNameOrOptions extends { schema: keyof DatabaseWithoutInternals }
  ? DatabaseWithoutInternals[DefaultSchemaEnumNameOrOptions["schema"]]["Enums"][EnumName]
  : DefaultSchemaEnumNameOrOptions extends keyof DefaultSchema["Enums"]
  ? DefaultSchema["Enums"][DefaultSchemaEnumNameOrOptions]
  : never

export type CompositeTypes<
  PublicCompositeTypeNameOrOptions extends
    | keyof DefaultSchema["CompositeTypes"]
    | { schema: keyof DatabaseWithoutInternals },
  CompositeTypeName extends PublicCompositeTypeNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals
  }
    ? keyof DatabaseWithoutInternals[PublicCompositeTypeNameOrOptions["schema"]]["CompositeTypes"]
    : never = never
> = PublicCompositeTypeNameOrOptions extends { schema: keyof DatabaseWithoutInternals }
  ? DatabaseWithoutInternals[PublicCompositeTypeNameOrOptions["schema"]]["CompositeTypes"][CompositeTypeName]
  : PublicCompositeTypeNameOrOptions extends keyof DefaultSchema["CompositeTypes"]
  ? DefaultSchema["CompositeTypes"][PublicCompositeTypeNameOrOptions]
  : never

export const Constants = {
  "graphql_public": {
          Enums: {

          }
        },"public": {
          Enums: {
            "account_status": ["active", "suspended", "deleted"],"ad_placement_type": ["homepage", "directory", "category", "events"],"ad_rotation_strategy": ["fixed", "rotating"],"ad_size": ["small", "medium", "large"],"content_status": ["draft", "published", "suspended"],"deletion_state": ["requested", "confirmed", "processing", "completed"],"listing_tier": ["free", "premium"],"user_role": ["customer", "administrator"]
          }
        }
} as const
