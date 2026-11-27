# Logical data model

## 1. Business entities

Every key includes `client_code`. Ids are only unique within a client. For example, customer 1002 exists in both BRANDA and BRANDB.

```mermaid
erDiagram
    CLIENT ||--o{ CUSTOMER : has
    CLIENT ||--o{ ORDER : has
    CUSTOMER ||--o{ ORDER : places
    ORDER ||--o{ ORDER_STATUS_EVENT : "moves through"
    ORDER ||--o{ ORDER_ATTRIBUTE : "described by"

    CLIENT {
        string client_code PK
        string timezone "seed, D10"
    }
    CUSTOMER {
        string client_code PK, FK
        string customer_id PK
        string email "personal data"
        string first_name "personal data"
        string postcode "personal data"
        boolean marketing_opt_in
        timestamp updated_at
    }
    ORDER {
        string client_code PK, FK
        string order_id PK
        string customer_id FK
        string order_ref
        string status "current"
        decimal total_price
        string currency
        timestamp created_at
        timestamp updated_at
        timestamp deleted_at "soft delete"
    }
    ORDER_STATUS_EVENT {
        string client_code PK, FK
        string event_id PK
        string order_id FK
        string status
        timestamp event_time "business time"
        timestamp inserted_at "load time"
    }
    ORDER_ATTRIBUTE {
        string client_code PK, FK
        string order_id PK, FK
        string attribute_code PK "finance_type, part_exchange, deposit_paid"
        string value
    }
```

- **Status** is a fixed list: created, reserved, paid, delivered, cancelled (D14).
- **Order attributes** arrive with the order's `created` event and change rarely (A1, confirmed by RockarTech). Only the current value is needed, so they are pivoted onto the order rather than tracked over time.
- **Customer** changes over time. In the sample, 2 customers (BRANDA 1004 and BRANDB 1002) opt out of marketing in batch 2. Only staging models customers (D15). See section 4.

## 2. Physical model: from entity to table

| Entity | raw / staging | intermediate (clean, one row per key) | mart |
|---|---|---|---|
| Client | `seeds.client_timezones` | | `client_code` on every table |
| Customer | `raw.customers` → `stg_customers` | | not modelled (D15) |
| Order | `raw.orders` → `stg_orders` | `int_orders` (latest version) | `fct_orders` |
| Order status event | `raw.order_status_history` → `stg_order_status_history` | `int_order_events` (deduped) | `fct_order_status_history` |
| Order attribute | `raw.order_attributes` → `stg_order_attributes` | `int_order_attributes` (pivoted) | columns on `fct_orders` |
| (technical) | all staging | `int_order_loads` (watermark, D24) | `_loaded_at` on both marts |
| (technical) | all staging | | `audit.data_audit` (D12) |

Reading rules:
- staging reads raw;
- intermediate reads staging;
- marts read only intermediate;
- `audit.data_audit` reads staging and intermediate, because its job is to report what intermediate drops.

## 3. The marts in star-schema terms

| Table | Grain | Kimball type |
|---|---|---|
| `fct_orders` | one row per order | **Accumulating snapshot fact.** One row per order, updated as it moves on, with milestone times (`created_at`, `first_paid_at`). |
| `fct_order_status_history` | one row per status period of an order | **Status-period fact** (SCD2-shaped): `valid_from`, `valid_to`, `is_current`. |

- `order_id` and `order_ref` are degenerate dimensions.
- `finance_type`, `has_part_exchange` and `is_deposit_paid` would form a junk dimension in a larger model.
- `dim_customer`, `dim_client` and `dim_date` are not built. The brief asks for neither, and they would hold almost no attributes. `customer_id` and `client_code` are kept as keys, so they can be added later without changing the facts.

## 4. Customer history (SCD2): not built

Decided not to build it: see D25 in [decisions.md](decisions.md) for the reasoning and how it would be built.
