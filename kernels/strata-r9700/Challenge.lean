import WaveTheorem.Campaign.StrataR9700

set_option autoImplicit false

namespace Challenge.strata_r9700

axiom ldsMax_granule_dvd :
    WaveTheorem.AMD.r9700.ldsAllocGranuleBytes ∣
      WaveTheorem.Campaign.StrataR9700.Resource.maxSharedBytes

axiom ldsNoCliff :
    WaveTheorem.AMD.r9700.ldsBytesPerCu ≥
      WaveTheorem.AMD.alignUp WaveTheorem.AMD.r9700.ldsAllocGranuleBytes
        WaveTheorem.Campaign.StrataR9700.Resource.maxSharedBytes

axiom ldsWorstBlocksOne :
    WaveTheorem.AMD.r9700.ldsBytesPerCu /
      WaveTheorem.AMD.alignUp WaveTheorem.AMD.r9700.ldsAllocGranuleBytes
        WaveTheorem.Campaign.StrataR9700.Resource.maxSharedBytes = 1

axiom vgprBudgetBelowMax_refuted (b : Nat)
    (hb : b < WaveTheorem.Campaign.StrataR9700.Resource.maxVgpr) :
    b / WaveTheorem.Campaign.StrataR9700.Resource.maxVgpr = 0

axiom vgprBudgetAtMax_keepsOneWave (b : Nat)
    (hb : WaveTheorem.Campaign.StrataR9700.Resource.maxVgpr ≤ b) :
    1 ≤ b / WaveTheorem.Campaign.StrataR9700.Resource.maxVgpr

axiom flashNext_qsaWidth_ne_nEmbD :
    WaveTheorem.Campaign.StrataR9700.qsaWidth WaveTheorem.Campaign.StrataR9700.Shapes.flashNext ≠
      WaveTheorem.Campaign.StrataR9700.Shapes.flashNext.nEmbD

axiom shippedHeaders_qsaWidth_eq_ssmValueDim :
    WaveTheorem.Campaign.StrataR9700.qsaWidth WaveTheorem.Campaign.StrataR9700.Shapes.flashNext =
      WaveTheorem.Campaign.StrataR9700.ssmValueDim WaveTheorem.Campaign.StrataR9700.Shapes.flashNext ∧
      WaveTheorem.Campaign.StrataR9700.qsaWidth WaveTheorem.Campaign.StrataR9700.Shapes.q4Big =
        WaveTheorem.Campaign.StrataR9700.ssmValueDim WaveTheorem.Campaign.StrataR9700.Shapes.q4Big ∧
      WaveTheorem.Campaign.StrataR9700.qsaWidth WaveTheorem.Campaign.StrataR9700.Shapes.q4Deep =
        WaveTheorem.Campaign.StrataR9700.ssmValueDim WaveTheorem.Campaign.StrataR9700.Shapes.q4Deep ∧
      WaveTheorem.Campaign.StrataR9700.qsaWidth WaveTheorem.Campaign.StrataR9700.Shapes.q4Lite =
        WaveTheorem.Campaign.StrataR9700.ssmValueDim WaveTheorem.Campaign.StrataR9700.Shapes.q4Lite ∧
      WaveTheorem.Campaign.StrataR9700.qsaWidth WaveTheorem.Campaign.StrataR9700.Shapes.q4Mid =
        WaveTheorem.Campaign.StrataR9700.ssmValueDim WaveTheorem.Campaign.StrataR9700.Shapes.q4Mid

axiom shippedHeaders_qsaWidth_ne_nEmbD :
    WaveTheorem.Campaign.StrataR9700.qsaWidth WaveTheorem.Campaign.StrataR9700.Shapes.flashNext ≠
      WaveTheorem.Campaign.StrataR9700.Shapes.flashNext.nEmbD ∧
      WaveTheorem.Campaign.StrataR9700.qsaWidth WaveTheorem.Campaign.StrataR9700.Shapes.q4Big ≠
        WaveTheorem.Campaign.StrataR9700.Shapes.q4Big.nEmbD ∧
      WaveTheorem.Campaign.StrataR9700.qsaWidth WaveTheorem.Campaign.StrataR9700.Shapes.q4Deep ≠
        WaveTheorem.Campaign.StrataR9700.Shapes.q4Deep.nEmbD ∧
      WaveTheorem.Campaign.StrataR9700.qsaWidth WaveTheorem.Campaign.StrataR9700.Shapes.q4Lite ≠
        WaveTheorem.Campaign.StrataR9700.Shapes.q4Lite.nEmbD ∧
      WaveTheorem.Campaign.StrataR9700.qsaWidth WaveTheorem.Campaign.StrataR9700.Shapes.q4Mid ≠
        WaveTheorem.Campaign.StrataR9700.Shapes.q4Mid.nEmbD

axiom qsaWidth_ne_nEmbD :
    WaveTheorem.Campaign.StrataR9700.InklingMini.qsaWidth ≠
      WaveTheorem.Campaign.StrataR9700.InklingMini.nEmbD

axiom oProjWeightBytes_check :
    (WaveTheorem.Campaign.StrataR9700.InklingMini.qsaWidth *
      WaveTheorem.Campaign.StrataR9700.InklingMini.nEmbD) / 32 * 34 =
      WaveTheorem.Campaign.StrataR9700.InklingMini.oProjWeightBytes

axiom strataSwaRing_fixed :
    WaveTheorem.Campaign.StrataR9700.SwaRing.strataSwaRing = 1024

axiom strataSwaMaxPages_16 :
    WaveTheorem.Campaign.StrataR9700.SwaRing.strataSwaMaxPages = 16

axiom window_eq_fp8RowBytes :
    WaveTheorem.Campaign.StrataR9700.SwaRing.inklingSwaWindow =
      WaveTheorem.Campaign.fp8RowBytes

axiom window_eq_strataSwaRing :
    WaveTheorem.Campaign.StrataR9700.SwaRing.inklingSwaWindow =
      WaveTheorem.Campaign.StrataR9700.SwaRing.strataSwaRing

axiom documented_default_refuted :
    WaveTheorem.Campaign.StrataR9700.DocVsCode.documentedDefaultOn ≠
      WaveTheorem.Campaign.StrataR9700.DocVsCode.codeDefaultOn

end Challenge.strata_r9700

#check Challenge.strata_r9700.ldsMax_granule_dvd
#check Challenge.strata_r9700.ldsNoCliff
#check Challenge.strata_r9700.ldsWorstBlocksOne
#check Challenge.strata_r9700.vgprBudgetBelowMax_refuted
#check Challenge.strata_r9700.vgprBudgetAtMax_keepsOneWave
#check Challenge.strata_r9700.flashNext_qsaWidth_ne_nEmbD
#check Challenge.strata_r9700.shippedHeaders_qsaWidth_eq_ssmValueDim
#check Challenge.strata_r9700.shippedHeaders_qsaWidth_ne_nEmbD
#check Challenge.strata_r9700.qsaWidth_ne_nEmbD
#check Challenge.strata_r9700.oProjWeightBytes_check
#check Challenge.strata_r9700.strataSwaRing_fixed
#check Challenge.strata_r9700.strataSwaMaxPages_16
#check Challenge.strata_r9700.window_eq_fp8RowBytes
#check Challenge.strata_r9700.window_eq_strataSwaRing
#check Challenge.strata_r9700.documented_default_refuted
