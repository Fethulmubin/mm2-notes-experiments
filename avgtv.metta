(: prior-alpha (-> Number))
(= (prior-alpha) 1.0)

(: prior-beta (-> Number))
(= (prior-beta) 1.0)

(: default_k (-> Number))
(= (default_k) 800.0)

(: lookahead (-> Number))
(= (lookahead) 1.0)

(: max-count (-> Number))
(= (max-count) 1e9)

(= (my-min $a $b) (if (< $a $b) $a $b))
(= (my-max $a $b) (if (> $a $b) $a $b))

(: count->confidence (-> Number Number))
(= (count->confidence $cnt) (/ $cnt (+ $cnt (lookahead))))

(: confidence->count (-> Number Number))
(=(confidence->count $conf) (
    let* (
       ( $cf (my-min $conf 0.9999998))
       ( $count (/ (* (default_k) $cf) (- 1.0 $cf)))
    )
      $count
))

(=(beta_mean $alpha $beta) (
   let $result  (/ $alpha (+ $alpha $beta)) (mean $result)
))

(=(beta_var $alpha $beta) (
    let* (
        ($a (* $alpha $beta))
        ($b (* (+ $alpha $beta) (+ $alpha $beta)))
        ($c (+ $alpha (+ $beta 1) ))
        ($var (/ $a (* $b $c)))
    )
        (variance $var)
))

(=(mean_accumulater $tv_list $pre_value)(
   if (== $tv_list ()) $pre_value (
       let* (
           ($head (car-atom $tv_list))
           ($tail (cdr-atom $tv_list))
           ($mean_value (get_beta_mean_var $head mean))
           ($accumulate (+ $mean_value $pre_value))
           ($dummy (mean_accumulater $tail $accumulate))
       )
            $dummy
   )
))

(=(var_accumulater $tv_list $pre_value $mean)(
    if (== $tv_list ()) $pre_value (
        let* (
            ($head (car-atom $tv_list))
           ($tail (cdr-atom $tv_list))
           ($mean_value_i (get_beta_mean_var $head mean))
           ($variance (get_beta_mean_var $head var))
           ($diff (- $mean_value_i $mean))
           ($relative_var (+ $variance (* $diff $diff)))
           ($rel_var_sum (+ $relative_var $pre_value))
           ($dummy (var_accumulater $tail $rel_var_sum $mean))
        )
           $dummy
    )
))

(= (find_alpha $mean $variance)
   (let* (
       ($one_minus_mean (- 1 $mean))
       ($mean_prod (* $mean $one_minus_mean))
       ($mean_prod_div_var (/ $mean_prod $variance))
       ($mean_prod_div_var_minus1 (- $mean_prod_div_var 1))
       ($result (* $mean $mean_prod_div_var_minus1))
   )
   $result
   )
)

(= (find_beta $mean $variance)
   (let* (
       ($one_minus_mean (- 1 $mean))
       ($mean_prod (* $mean $one_minus_mean))
       ($mean_prod_div_var (/ $mean_prod $variance))
       ($mean_prod_div_var_minus1 (- $mean_prod_div_var 1))
       ($result (* $one_minus_mean $mean_prod_div_var_minus1))
   )
   $result
   )
)

(=(mk_stv $mean $variance) (
   let* (
     ($alpha (find_alpha $mean $variance))
     ($beta (find_beta $mean $variance))
     ($count-ch (let* (
          ($sum_ab (+ $alpha $beta))
          ($sum_priors (+ (prior-alpha) (prior-beta)))
          ($count2 (- $sum_ab $sum_priors))
         )
     $count2))
     ($count (my-max $count-ch 0.1))
     ($confidence (/ $count (+ $count (default_k))))
     ($mode  (
    if (and (> $alpha 1) (> $beta 1)) (
                / (- $alpha 1) (+ $alpha (- $beta 2))
    ) (
        if (and (<= $alpha 1) (> $beta 1)) 0 (
            if (and (< $alpha 1) (== $beta 1)) 1 
            (
                if (and (< $alpha 1) (< $beta 1)) $mean 1
            )
        )
    ))))
    ($mode $confidence)
))

(=(mk_distribution $tv) (
    let* (
         (($label $tv_mean $tv_conf) $tv)
         ($count (confidence->count $tv_conf))
         ($pos_count (* $tv_mean $count))
         ($alpha (+ (prior-alpha) $pos_count) )
         ($beta (+ (prior-beta) (- $count $pos_count ))) 
         ($_beta_dist (_beta_distribution $alpha $beta))
    )
       $_beta_dist        
))

(=(_beta_distribution $alpha $beta)(
     let*(
        ($beta_mean (beta_mean $alpha $beta))
        ($beta_variance (beta_var $alpha $beta))
     )
     (Beta $beta_mean $beta_variance)
))

(=(mk_distribution_list $patten_list)
     (collapse (mk_distribution (superpose $patten_list)))
)

(=(get_beta_mean_var $beta $key)(
    let (Beta (mean $mean) (variance $variance )) $beta (
        if (== $key mean) $mean $variance
      )))

(= (tuple-count $atom) (size-atom $atom))

(=(avrg_tv $tv) (
    let* (
        ($tv_list (mk_distribution_list $tv))
        ($size (tuple-count $tv_list))
        ($mean (let $sum (mean_accumulater $tv_list 0) (/ $sum $size)))
        ($re_variance (let $var_sum  (var_accumulater $tv_list 0 $mean) (/ $var_sum $size)))
        ($finalAnswer (mk_stv $mean $re_variance))
    )
    $finalAnswer
))

!(avrg_tv (
    (tv1 0.8 0.9)
    (tv2 0.6 0.85)
    (tv3 0.7 0.95)
))