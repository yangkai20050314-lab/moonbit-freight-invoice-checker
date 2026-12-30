///|
/// Length unit supported by contract volumetric rules.
#derive(Eq, Debug)
pub(all) enum LengthUnit {
  Cm
  Inch
}

///|
/// Weight unit supported by contract volumetric rules.
#derive(Eq, Debug)
pub(all) enum WeightUnit {
  Kg
  Lb
}

///|
/// Which basis governed a piece's chargeable weight before ceiling rounding.
#derive(Eq, Debug)
pub(all) enum WeightBasis {
  Actual
  Volumetric
  Equal
}

///|
/// Overall verification verdict for a shipment or invoice.
/// Blocked means at least one validation, conflict, or currency error stopped
/// settlement; the checker never fabricates a passing result.
#derive(Eq, Debug)
pub(all) enum AuditStatus {
  Matched
  VarianceFound
  Blocked
}

///|
/// Machine-readable issue codes for fail-closed freight invoice auditing.
#derive(Eq, Debug)
pub(all) enum IssueCode {
  InvalidDivisor
  InvalidRoundingStep
  MissingDimension
  NonPositiveDimension
  MissingWeight
  NonPositiveWeight
  MissingUnit
  UnitMismatch
  MissingInvoiceId
  MissingLineKey
  MissingCurrency
  InvalidCurrency
  MixedCurrency
  CurrencyMismatch
  MissingAmount
  InvalidAmount
  MissingInvoiceHeader
  MissingChargeLines
  DuplicateInvoiceHeaderConflict
  LineKeyConflict
  ArithmeticOverflow
}

///|
/// Structured audit issue with exact source row provenance.
#derive(Eq, Debug)
pub(all) struct AuditIssue {
  code : IssueCode
  entity_id : String
  source_rows : Array[Int32]
  detail : String
}

///|
/// Contract rating rule for volumetric and chargeable weight.
/// - `volumetric_divisor`: positive integer divisor (e.g. 5000 for cm^3/kg).
/// - `rounding_step_mg`: positive step in micro-units (1 kg = 1_000_000; 0.5 kg = 500_000).
/// - `per_piece_mode`: true applies max(actual, volumetric) + ceiling per piece, then sums.
#derive(Eq, Debug)
pub(all) struct TariffRule {
  length_unit : LengthUnit
  weight_unit : WeightUnit
  volumetric_divisor : Int64
  rounding_step_mg : Int64
  per_piece_mode : Bool
}

///|
/// Default international air/express contract rule:
/// cm, kg, divisor 5000, ceiling to 0.5 kg per piece.
pub fn default_cm_kg_rule() -> TariffRule {
  {
    length_unit: Cm,
    weight_unit: Kg,
    volumetric_divisor: 5000L,
    rounding_step_mg: 500_000L,
    per_piece_mode: true,
  }
}

///|
/// Parcel dimension and actual weight input.
/// - Dimensions are stored in centi-units (0.01 cm or 0.01 in): 40 cm => 4000L.
/// - Weight is stored in micro-units (10^-6 kg or 10^-6 lb): 8.01 kg => 8_010_000L.
/// - Missing fields are explicitly None so the engine never silently fills 0.
#derive(Eq, Debug)
pub(all) struct ParcelInput {
  source_row : Int32
  shipment_id : String
  parcel_id : String
  length_centi : Int64?
  width_centi : Int64?
  height_centi : Int64?
  actual_mg : Int64?
  length_unit_raw : String
  weight_unit_raw : String
}

///|
/// Per-piece exact weight calculation result.
#derive(Eq, Debug)
pub(all) struct PieceWeightResult {
  source_row : Int32
  parcel_id : String
  actual_mg : Int64
  /// Exact raw volume in 10^-6 (length_unit)^3; dividing by divisor yields micro-weight.
  volumetric_raw : Int64
  /// Floor of volumetric weight in micro-units.
  volumetric_mg_floor : Int64
  /// Exact remainder volumetric_raw % divisor (0 when exact).
  volumetric_rem : Int64
  divisor : Int64
  basis : WeightBasis
  chargeable_mg : Int64
}

///|
/// Shipment-level weight audit report comparing per-piece sum against consolidated billing.
#derive(Eq, Debug)
pub(all) struct ShipmentWeightReport {
  shipment_id : String
  status : AuditStatus
  pieces : Array[PieceWeightResult]
  /// Authoritative billable weight under contract rule (None when Blocked).
  chargeable_mg : Int64?
  /// Sum of per-piece chargeable weights (None when Blocked).
  per_piece_total_mg : Int64?
  /// Consolidated reference: max(sum actual, sum volumetric) rounded up once.
  consolidated_actual_mg : Int64?
  consolidated_volumetric_mg_floor : Int64?
  consolidated_volumetric_rem : Int64?
  consolidated_chargeable_mg : Int64?
  /// per_piece_total_mg - consolidated_chargeable_mg, highlighting billing-mode variance.
  consolidation_gap_mg : Int64?
  issues : Array[AuditIssue]
}

///|
/// Raw invoice charge detail line.
/// Invoice IDs and line keys remain exact strings so leading zeros ("001" vs "1") are never merged.
#derive(Eq, Debug)
pub(all) struct ChargeLineInput {
  source_row : Int32
  invoice_id : String
  line_key : String
  charge_type : String
  currency : String
  amount_cents : Int64?
  raw_amount : String
}

///|
/// Invoice header record declaring the carrier's billed total.
#derive(Eq, Debug)
pub(all) struct InvoiceHeaderInput {
  source_row : Int32
  invoice_id : String
  shipment_id : String
  currency : String
  stated_total_cents : Int64?
  raw_total : String
}

///|
/// Accepted (post-deduplication) charge line retained in the uncontested subtotal.
#derive(Eq, Debug)
pub(all) struct AcceptedChargeLine {
  source_row : Int32
  invoice_id : String
  line_key : String
  charge_type : String
  currency : String
  amount_cents : Int64
  duplicate_count : Int32
}

///|
/// Exact duplicate import record (counted once; extra rows recorded for audit trail).
#derive(Eq, Debug)
pub(all) struct DuplicateRecord {
  invoice_id : String
  line_key : String
  charge_type : String
  currency : String
  amount_cents : Int64
  kept_source_row : Int32
  dropped_source_rows : Array[Int32]
}

///|
/// Conflicting rows sharing the same (invoice_id, line_key) with inconsistent fields.
/// Every row in the conflict group is quarantined out of the accepted sum.
#derive(Eq, Debug)
pub(all) struct ConflictGroup {
  invoice_id : String
  line_key : String
  rows : Array[ChargeLineInput]
  reason : String
}

///|
/// Invoice-level reconciliation report.
/// - `variance_cents = stated_total_cents - detail_sum_cents` (positive means carrier overbilled).
/// - Both `detail_sum_cents` and `variance_cents` are None whenever status is Blocked.
/// - `uncontested_sum_cents` records the sum of accepted non-conflicting lines for audit reference
///   only and is never treated as a verified invoice total while status is Blocked.
#derive(Eq, Debug)
pub(all) struct InvoiceAuditReport {
  invoice_id : String
  shipment_id : String
  currency : String
  status : AuditStatus
  stated_total_cents : Int64?
  detail_sum_cents : Int64?
  variance_cents : Int64?
  uncontested_sum_cents : Int64?
  accepted_lines : Array[AcceptedChargeLine]
  exact_duplicates : Array[DuplicateRecord]
  conflict_groups : Array[ConflictGroup]
  issues : Array[AuditIssue]
}

///|
/// Combined audit report across shipments and invoices.
#derive(Eq, Debug)
pub(all) struct FullAuditReport {
  shipments : Array[ShipmentWeightReport]
  invoices : Array[InvoiceAuditReport]
  global_issues : Array[AuditIssue]
}

///|
pub fn LengthUnit::label(self : LengthUnit) -> String {
  match self {
    Cm => "cm"
    Inch => "in"
  }
}

///|
pub fn WeightUnit::label(self : WeightUnit) -> String {
  match self {
    Kg => "kg"
    Lb => "lb"
  }
}

///|
pub fn WeightBasis::label(self : WeightBasis) -> String {
  match self {
    Actual => "ACTUAL"
    Volumetric => "VOLUMETRIC"
    Equal => "EQUAL"
  }
}

///|
pub fn AuditStatus::label(self : AuditStatus) -> String {
  match self {
    Matched => "MATCHED"
    VarianceFound => "VARIANCE_FOUND"
    Blocked => "BLOCKED"
  }
}

///|
pub fn IssueCode::label(self : IssueCode) -> String {
  match self {
    InvalidDivisor => "INVALID_DIVISOR"
    InvalidRoundingStep => "INVALID_ROUNDING_STEP"
    MissingDimension => "MISSING_DIMENSION"
    NonPositiveDimension => "NON_POSITIVE_DIMENSION"
    MissingWeight => "MISSING_WEIGHT"
    NonPositiveWeight => "NON_POSITIVE_WEIGHT"
    MissingUnit => "MISSING_UNIT"
    UnitMismatch => "UNIT_MISMATCH"
    MissingInvoiceId => "MISSING_INVOICE_ID"
    MissingLineKey => "MISSING_LINE_KEY"
    MissingCurrency => "MISSING_CURRENCY"
    InvalidCurrency => "INVALID_CURRENCY"
    MixedCurrency => "MIXED_CURRENCY"
    CurrencyMismatch => "CURRENCY_MISMATCH"
    MissingAmount => "MISSING_AMOUNT"
    InvalidAmount => "INVALID_AMOUNT"
    MissingInvoiceHeader => "MISSING_INVOICE_HEADER"
    MissingChargeLines => "MISSING_CHARGE_LINES"
    DuplicateInvoiceHeaderConflict => "DUPLICATE_INVOICE_HEADER_CONFLICT"
    LineKeyConflict => "LINE_KEY_CONFLICT"
    ArithmeticOverflow => "ARITHMETIC_OVERFLOW"
  }
}
