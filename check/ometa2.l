;;; KSWorld's KScript2 compiler passes, OMeta2 grammar classes, run from their sources on Maru's PEG (ometa2.l, ometa2.g):
;;; their rule methods a tpeg grammar each, their Smalltalk actions run with the rules' bindings and the grammar's object.
(require "ometa2.l")
(define ok 1)
(define-function listed (v) (if (array? v) (map listed (array->list v)) v))	; an array, and arrays in it, as lists
(define-function expect (what got want)
  (or (equal got want) (let () (set ok ()) (print "FAIL " what ": got ") (dump got) (print ", want ") (dump want) (println))))

;; ometa2.g reads OMeta2's rule syntax to tpeg's rules
(expect "a rule with a list pattern, a value, a binding and a result"
	(let ((p (text-parser-for-on <ometa2> "var :extraDep =\n\tanything:src anything:v\n\t\t-> [{#quoted. #(). {#var. src. v}}]")))
	  (text-parser-invoke-rule 'rule $rule p) (<text-parser>-result p))
	'(var (match-all (assign-result src (match-any)) (assign-result v (match-any)) (result-expr (smalltalk "{#quoted. #(). {#var. src. v}}"))) (extraDep)))

;; every rule KSWorld's OMeta2 classes write reads: a method ksworld-source.l reads no tree for is a rule, and one ometa2.g
;; can't read was dropped from its grammar without a word (``if'', Class.rule(args) and _ were, in 26 rules)
;; ksworld/ is Frank's image as it was, so its OMeta2 subclasses are these (the parsers read text, the rest trees)
(let ((dropped ()))
  (list-do class '(KSParser KSParser2 KSODFFormulaParser KSCompiler KSQuoteTranslator KSQuoteTranslator2 KSReturnVisitor
		   KSReturnVisitor2 KSDeclVisitor KSVariableAttributor2 KSQuoteAttributor KSQuoteAttributor2 KSBlockSimplifier KSBreakFinder)
    (let* ((path (concat-strings "ksworld/" (symbol->string class) ".st")) (def (ks-source-class-of path))
	   (ivars (map symbol->string (caddr def))) (cvs (ks-source-classvars path)) (text? (member? class '(KSParser KSParser2 KSODFFormulaParser))))
      (or (= 'OMeta2 (cadr def)) (push dropped (list class 'is-not-OMeta2)))
      (list-do m (ks-source-methods path)
	(and (= 'instance (<ks-source-method>-side m)) (not (<ks-source-method>-tree m))
	     (not (ometa2-rule (<ks-source-method>-source m) ivars cvs text?))
	     (push dropped (list class (<ks-source-method>-selector m)))))))
  (expect "every OMeta2 rule in ksworld/ reads" dropped ()))

;; ``abc'' is OMeta2's seq: those characters, no spaces skipped first, answering the string
(tpeg-define '(<ometa-seq-test> <text-parser> ()) (list (ometa2-rule "kw = ``min'' | ``max''" () () 1)))
(expect "``min'' matches its characters and answers them"
	(let ((p (text-parser-for-on <ometa-seq-test> "max"))) (and (text-parser-invoke-rule 'kw $kw p) (<text-parser>-result p))) "max")
(expect "but not after a space"
	(text-parser-invoke-rule 'kw $kw (text-parser-for-on <ometa-seq-test> " max")) ())

;; Class.rule(args), a foreign rule, as KSCompiler asks KSBreakFinder.hasBreak(s): whether a loop's body breaks out of it.
;; hasBreak pushes its argument back (empty(tree)) before a choice, not a rule, and matches the rest with _
(define-function braced (x) (if (pair? x) (list->array (map braced x)) x))	; OMeta2's trees are brace arrays
(expect "hasBreak, on a break, one inside a send, one inside a loop of its own, and none"
	(map (lambda (tree) (ometa2-foreign 'KSBreakFinder 'hasBreak (list (braced tree))))
	     '((break "") (begin "" (send "" foo (break ""))) (while "" (var "c" c) (break "")) (var "x" x)))
	'(t t () ()))

;; KSQuoteAttributor2 marks the nodes inside a stream expression that make streams: a send, a call, a field reference, and
;; a list holding one; the stream expression's own call and what holds no stream it leaves alone
(ometa2-load-class 'KSQuoteAttributor2 ())
(let* ((inner (list 'call "" '(var "timerE" timerE) 100))
       (body (list 'func "" '(x) () () '(var "x" x)))
       (send (list 'send "" 'mapE inner body))
       (tree (list 'call "" (list 'var "$$" (string->symbol "$$")) send))
       (attrs (ometa2-match 'KSQuoteAttributor2 'start tree ())))
  (expect "the send and the call inside are marked"
	  (list (ks-send attrs '_includesKey (list send) () attrs) (ks-send attrs '_includesKey (list inner) () attrs)) '(t t))
  (expect "the outer call and a plain variable are not"
	  (list (ks-send attrs '_includesKey (list tree) () attrs) (ks-send attrs '_includesKey (list (caddr inner)) () attrs)) '(() ())))

;; KSQuoteTranslator2, the pass that gives a stream expression its meaning, reads from its source and opens KSWorld's
;; construction code for $$(timerE(100)): a block declaring pvtStrm as a new KSNewEventStream
(ks-load-source-class 'KSProtoObject)
(ks-load-source-class 'KSNewEventStream)
(ometa2-load-class 'KSQuoteTranslator2 ())
(let* ((call (list 'call "timerE(100)" '(var "timerE" timerE) 100))
       (tree (list 'call "$$(timerE(100))" (list 'var "$$" (string->symbol "$$")) call))
       (attrs (ometa2-match 'KSQuoteAttributor2 'start tree ()))
       (code (ometa2-match 'KSQuoteTranslator2 'start tree (list attrs))))
  (set code (listed code))	; its trees are Smalltalk's brace arrays, Maru arrays
  (expect "a block that declares the stream" (list (car code) (caddr code)) '(begin (decl "pvtStrm" (quote pvtStrm) (new "" (var "KSNewEventStream" KSNewEventStream)))))
  ;; the sub-stream it adds for timerE, and the finish from it, are the plan's acceptance test for step 3d
  )

;; a match that fails leaves the reader as it found it: the running grammar and parser are restored
(ks-parse-or-nil (lambda () (ometa2-match 'KSQuoteAttributor2 'hasStreamInnerNoSuchRule '(x) ())))
(expect "after a failed match, no grammar or parser is left running" (list *ometa2-host* *ometa2-parser*) '(() ()))

(println (if ok "ometa2 ok" "ometa2 FAILED"))
