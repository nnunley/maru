;;; ometa2.l -- OMeta2 grammar classes (KSWorld's KScript2 compiler: KSParser2, KSQuoteTranslator2 ...) run from their sources
;;; on Maru's PEG.  A class's rule methods ("name :args = choice", read by ometa2.g) become a tpeg grammar of their own,
;;; <ometa-CLASS>, over any source; its other methods are Smalltalk (ksworld-source.l), its support.  A Smalltalk expression in a
;;; rule (an action, a predicate, a result, a rule's argument) is read by squeak.g as the class's methods are, and runs with the
;;; rule's bindings as its variables and the grammar's own object as self, so self nextId is the class's method from its source.
;;;
;;;   (ometa2-load-class class)        defines <ometa-CLASS> from ksworld/CLASS.st (its superclasses' rules first)
;;;   (ometa2-match class rule input args)   rule matched against input, as CLASS match: input with: #rule withArgs: args
;;;
;;; OMeta2's own rules (anything, empty, end, exactly, token, spaces ...) are Maru's PEG's or in <ometa2-base>.
(require "ksworld-source.l")
(require "source-parser.l")
(define-function ometa2-rule-term? (x)	; rule(args), maybe bound
  (and (pair? x) (or (= 'match-rule (car x)) (and (= 'assign-result (car x)) (pair? (caddr x)) (= 'match-rule (car (caddr x)))))))
(define-function ometa2-fold-push (terms)	; empty(x) then rule(args), maybe bound, is rule(args, x); before anything else it stays
  (let ((out ()))
    (while terms
      (let ((t (car terms)) (next (cadr terms)))
	(if (and (pair? t) (= 'ometa2-push (car t)) (ometa2-rule-term? next))
	    (let () (push out (if (= 'assign-result (car next))
				  `(assign-result ,(cadr next) (match-rule ,@(cdr (caddr next)) ,@(cdr t)))
				`(match-rule ,@(cdr next) ,@(cdr t))))
		 (set terms (cddr terms)))
	  (push out t) (set terms (cdr terms)))))
    (list-reverse! out)))
(define-function ometa2-seq (terms result)	; a sequence, its last value the result if there is one
  (let ((ts (ometa2-fold-push (if result (concat-list terms (list `(result-expr ,result))) terms))))
    (cond ((not ts) '(match-all)) ((not (cdr ts)) (car ts)) (else `(match-all ,@ts)))))

(tpeg-load "ometa2.g")
(define ometa2-match)	; forward: ometa2.st's primitives call these
(define ometa2-fail)
(ks-load-library "ometa2.st")

;; the Smalltalk in rules: compiled once each, kept by number, run with the rule's bindings and the grammar's object
(define *ometa2-actions* (array))
(define *ometa2-host* ())	; the grammar object whose rules are running: self in their Smalltalk
(define *ometa2-parser* ())	; and the parser running them, for apply:withArgs:
;; an action fails its alternative, as OMeta2Fail signal does in OMeta2: it throws to the action running, which answers
;; ometa2-failed, and the rule's sequence checks for that (ometa2-finish)
(define *ometa2-fail* (cons 'ometa2-fail ()))
(define-function ometa2-fail () ((eval 'throw) *ometa2-fail* 'ometa2-failed))
(define-function ometa2-action (k env)
  (catch *ometa2-fail* (lambda () (ks-stream-curr (ks-eval (array-at *ometa2-actions* k) env *ometa2-host*)))))
(define-function ometa2-true? (v) (ks-truthy? v))
(define-function ometa2-compile (src ivars classvars)	; the number of a Smalltalk expression's tree
  (let ((p (text-parser-for-on <squeak> src)))
    (set *squeak-ivars* ivars) (set *squeak-classvars* classvars)
    (or (text-parser-invoke-rule 'statements $statements p) (error "OMeta2: can't read the Smalltalk " src))
    (array-append *ometa2-actions* `(begin ,@(<text-parser>-result p)))
    (- (array-length *ometa2-actions*) 1)))

;; a rule as ometa2.g reads it, made tpeg's: each Smalltalk expression run with the bindings the rule makes, and literals
;; matched as values (a tree's elements) or as characters (text)
(define-function ometa2-names (x out)	; the names a rule binds
  (cond ((not (pair? x)) out)
	((= 'assign-result (car x)) (ometa2-names (caddr x) (if (member? (cadr x) out) out (cons (cadr x) out))))
	(else (let () (list-do e x (set out (ometa2-names e out))) out))))
(define-function ometa2-finish (x names ivars classvars text?)
  (cond ((not (pair? x)) x)
	((and (= 'result-expr (car x)) (pair? (cadr x)) (= 'smalltalk (car (cadr x))))	; an action's value, unless it failed
	 `(match-all (assign-result ometa2-value (result-expr ,(ometa2-finish (cadr x) names ivars classvars text?)))
		     (peek-expr (not (= ometa2-value 'ometa2-failed)))
		     (result-expr ometa2-value)))
	((= 'smalltalk (car x))
	 `(ometa2-action ,(ometa2-compile (cadr x) ivars classvars) (list ,@(map (lambda (n) `(cons ',n ,n)) names))))
	((= 'ometa2-char (car x)) (if text? `(match-string ,(list->string (list (cadr x)))) `(match-object ,(cadr x))))
	((= 'ometa2-exactly (car x))	; a string is equal, not the same object, so in a tree: an element, then equal to it
	 (if text? `(match-string ,(cadr x))
	   `(match-all (assign-result ometa2-element (match-any)) (peek-expr (equal ometa2-element ,(cadr x))))))
	((= 'ometa2-seq (car x))	; OMeta2's seq: each character in turn, no spaces skipped, answering the string
	 (let ((cs ()))
	   (for (i 0 (string-length (cadr x))) (push cs (ometa2-finish `(ometa2-char ,(string-at (cadr x) i)) names ivars classvars text?)))
	   `(match-all ,@(list-reverse! cs) (result-expr ,(cadr x)))))
	((= 'ometa2-foreign (car x))	; Class.rule(args): its value, unless it failed
	 `(match-all (assign-result ometa2-value
				    (result-expr (ometa2-foreign ',(cadr x) ',(caddr x)
								 (list ,@(map (lambda (a) (ometa2-finish a names ivars classvars text?)) (cdddr x))))))
		     (peek-expr (not (= ometa2-value 'ometa2-failed)))
		     (result-expr ometa2-value)))
	((= 'ometa2-push (car x))	; empty(x) before a term that isn't a rule: x pushed back onto a tree's input
	 (if text? (error "OMeta2: empty(...) before " x " pushes onto text, which holds only its characters")
	   `(peek-expr (ometa2-push-input self (list ,@(map (lambda (a) (ometa2-finish a names ivars classvars text?)) (cdr x)))))))
	((= 'quote (car x)) x)
	((or (= 'match-zero-more (car x)) (= 'match-one-more (car x)))	; a repetition's value is a collection, an array, as OMeta2's
	 `(match-all (assign-result ometa2-many (,(car x) ,(ometa2-finish (cadr x) names ivars classvars text?)))
		     (result-expr (list->array ometa2-many))))
	(else (map (lambda (e) (ometa2-finish e names ivars classvars text?)) x))))
(define-function ometa2-rule (src ivars classvars text?)	; (NAME EXPRESSION PARAMETERS), or () if src isn't a rule
  (let ((p (text-parser-for-on <ometa2> src)))
    (and (text-parser-invoke-rule 'rule $rule p)
	 (let* ((r (<text-parser>-result p)) (names (ometa2-names (cadr r) (caddr r))))
	   (list (car r) (ometa2-finish (cadr r) names ivars classvars text?) (caddr r))))))

(define-function ometa2-push-input (p values)	; values ahead of p's input, as a call's arguments are (source-parser.l)
  (set (<source-parser>-position p) (source-parser-arguments (<source-parser>-source p) values (<source-parser>-position p)))
  1)
(define-function ometa2-rule-method (rule text?)	; made in a function so each closes over its own rule (on eval, a loop's
  (lambda (recv args env this)				; closures share its variables)
    (if (apply (if text? text-parser-invoke-rule source-parser-invoke-args) (cons rule (cons (eval (concat-symbol '$ rule)) (cons *ometa2-parser* args))))
	(if text? (<text-parser>-result *ometa2-parser*) (<source-parser>-result *ometa2-parser*))
      (ometa2-fail))))

(define-function ometa2-grammar-name (class) (string->symbol (concat-strings "<ometa-" (symbol->string class) ">")))
(define *ometa2-loaded* ())
(define-function ometa2-load-class (class text?)	; its Smalltalk support as a class, its rules as <ometa-CLASS>
  (unless (member? class *ometa2-loaded*)
    (push *ometa2-loaded* class)
    (ks-load-source-class class)
    (let* ((path (concat-strings "ksworld/" (symbol->string class) ".st"))
	   (def (ks-source-class-of path)) (ivars (map symbol->string (caddr def))) (cvs (ks-source-classvars path))
	   (rules ()))
      (list-do m (ks-source-methods path)
	(and (= 'instance (<ks-source-method>-side m)) (not (<ks-source-method>-tree m))
	     (let ((r (ometa2-rule (<ks-source-method>-source m) ivars cvs text?))) (and r (push rules r)))))
      (tpeg-define (list (ometa2-grammar-name class) (if text? '<text-parser> '<source-parser>) ()) (list-reverse! rules))
      ;; and, as in OMeta2, each rule a method of its class: applied on the parser running, self apply: #r withArgs: {...}
      (list-do r rules (ks-method class (car r) (ometa2-rule-method (car r) text?))))))

(define-function ometa2-try (class rule p args text?)	; class's rule on parser p: its result, or ometa2-failed
  (let ((host (ks-send (ks-class-named class) 'new () () ()))
	(saved-host *ometa2-host*) (saved-parser *ometa2-parser*))
    (set *ometa2-host* host) (set *ometa2-parser* p)
    (unwind-protect	; however the match ends, the grammar and parser running before it are running again
	(if (apply (if text? text-parser-invoke-rule source-parser-invoke-args) (cons rule (cons (eval (concat-symbol '$ rule)) (cons p args))))
	    (if text? (<text-parser>-result p) (<source-parser>-result p))
	  'ometa2-failed)
      (set *ometa2-host* saved-host) (set *ometa2-parser* saved-parser))))
(define-function ometa2-match (class rule input args)	; class match: input with: #rule withArgs: args
  (let* ((g (eval (ometa2-grammar-name class)))
	 (r (ometa2-try class rule (if (string? input) (text-parser-for-on g input) (source-parser-for g (list input))) args (string? input))))
    (if (= r 'ometa2-failed) (error "OMeta2: " class " didn't match " rule) r)))
;; Class.rule(args) in a rule, OMeta2's foreign rule: Class's rule on a tree of its own whose input is its arguments alone.
;; In OMeta2 it would go on to the caller's input after them; every one KSWorld writes (KSCompiler's
;; KSBreakFinder.hasBreak(s)) reads only its argument
(define-function ometa2-foreign (class rule args)
  (ometa2-load-class class ())
  (ometa2-try class rule (source-parser-for (eval (ometa2-grammar-name class)) ()) args ()))
