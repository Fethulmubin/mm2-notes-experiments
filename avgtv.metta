;; MM2 port: avgtv.mm2 — uses falling factorial iteration pattern
;;   Phase 2: falling pass accumulating Σ mean_i
;;   Phase 5: falling pass accumulating Σ [var_i + (mean_i-μ)²]
(= (avrg_tv $tv) (
    let* (
        ($tv_list (mk_distribution_list $tv))
        ($size (tuple-count $tv_list))
        ($mean (let $sum (mean_accumulater $tv_list 0) (// $sum $size)))
        ($re_variance (let $var_sum  (var_accumulater $tv_list 0 $mean) (// $var_sum $size)))
        ($finalAnswer (mk_stv $mean $re_variance))
    )
    $finalAnswer
))

(= (tuple-count) (
    if (== $1 ()) 0
    (+ 1 (tuple-count (cdr-atom $1)))
)
)

(= (mk_distribution_list $pattern_list)
   (collapse (mk_distribution (superpose $pattern_list))))

(= (mean_accumulater $tv_list $pre_value) (
    if (== $tv_list ()) $pre_value    ; base: return accumulated sum
    (let* (
        ($head       (car-atom $tv_list))
        ($tail       (cdr-atom $tv_list))
        ($mean_value (get_beta_mean_var $head mean))  ; extract mean number
        ($accumulate (+ $mean_value $pre_value))
        ($dummy      (mean_accumulater $tail $accumulate))
    )
    $dummy)
))

(= (var_accumulater $tv_list $pre_value $mean) (
    if (== $tv_list ()) $pre_value
    (let* (
        ($head         (car-atom $tv_list))
        ($tail         (cdr-atom $tv_list))
        ($mean_value_i (get_beta_mean_var $head mean))
        ($variance     (get_beta_mean_var $head var))
        ($diff         (- $mean_value_i $mean))        ; mean_i - global_mean
        ($relative_var (+ $variance (* $diff $diff)))  ; var_i + diff²
        ($rel_var_sum  (+ $relative_var $pre_value))
        ($dummy        (var_accumulater $tail $rel_var_sum $mean))
    )
    $dummy)
))

(= (mk_stv $mean $variance) (
    let* (
        ($alpha    (find_alpha $mean $variance))
        ($beta     (find_beta  $mean $variance))
        ($count-ch (- (+ $alpha $beta) (+ (prior-alpha) (prior-beta))))
        ($count    (max $count-ch 0.1))
        ($confidence (// $count (+ $count (default_k))))
        ($mode (
            if (and (> $alpha 1) (> $beta 1))
                (// (- $alpha 1) (+ $alpha (- $beta 2)))
            (if (and (<= $alpha 1) (> $beta 1)) 0
            (if (and (< $alpha 1) (== $beta 1)) 1
            (if (and (< $alpha 1) (< $beta 1)) $mean 1)))))
    )
    ($mode $confidence)
))