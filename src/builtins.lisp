;;;; builtins.lisp — Python built-in functions
;;;;
;;;; Each built-in is a py-function whose :cl-fn slot holds a CL lambda.
;;;; The global *builtins* hash-table maps name strings → py-function objects.

(defpackage :clython.builtins
  (:use :cl :clython.runtime)
  (:import-from :clython.runtime
                #:py-bool-from-cl
                #:py-bool-raw
                #:stop-iteration)
  (:export
   #:*builtins*
   ;; Individual built-in py-function objects
   #:+builtin-print+
   #:+builtin-repr+
   #:+builtin-str+
   #:+builtin-int+
   #:+builtin-float+
   #:+builtin-complex+
   #:+builtin-bool+
   #:+builtin-type+
   #:+builtin-len+
   #:+builtin-isinstance+
   #:+builtin-issubclass+
   #:+builtin-range+
   #:+builtin-list+
   #:+builtin-tuple+
   #:+builtin-dict+
   #:+builtin-set+
   #:+builtin-frozenset+
   #:+builtin-abs+
   #:+builtin-round+
   #:+builtin-import+
   #:+builtin-min+
   #:+builtin-max+
   #:+builtin-sum+
   #:+builtin-id+
   #:+builtin-hash+
   #:+builtin-callable+
   #:+builtin-iter+
   #:+builtin-next+
   #:+builtin-chr+
   #:+builtin-ord+
   #:+builtin-hex+
   #:+builtin-oct+
   #:+builtin-bin+
   #:+builtin-any+
   #:+builtin-all+
   #:+builtin-sorted+
   #:+builtin-reversed+
   #:+builtin-enumerate+
   #:+builtin-zip+
   #:+builtin-map+
   #:+builtin-filter+
   #:+builtin-input+
   #:+builtin-getattr+
   #:+builtin-setattr+
   #:+builtin-hasattr+
   #:+builtin-delattr+
   #:+builtin-staticmethod+
   #:+builtin-classmethod+
   #:+builtin-property+
   #:+builtin-format+
   #:+builtin-dir+))

(in-package :clython.builtins)

;;;; ─────────────────────────────────────────────────────────────────────────
;;;; Helper macro
;;;; ─────────────────────────────────────────────────────────────────────────

(defmacro defbuiltin (var-name py-name (&rest params) &body body)
  "Define a built-in function stored in VAR-NAME with Python name PY-NAME.
   PARAMS are CL lambda-list parameters; BODY is the implementation."
  `(defvar ,var-name
     (make-py-function
      :name ,py-name
      :cl-fn (lambda (,@params) ,@body))))

;;;; ─────────────────────────────────────────────────────────────────────────
;;;; Iteration helper (collect items from any iterable into a CL list)
;;;; ─────────────────────────────────────────────────────────────────────────

(defun collect-iter (iterable)
  "Exhaust a Python iterable and return a CL list of py-objects."
  (let ((it (py-iter iterable))
        (result '()))
    (block done
      (handler-bind
          ;; CL stop-iteration condition (built-in iterators)
          ((stop-iteration (lambda (c) (declare (ignore c)) (return-from done (nreverse result))))
           ;; Python StopIteration raised from user-defined __next__
           (py-exception
            (lambda (c)
              (let ((v (py-exception-value c)))
                (when (and (typep v 'py-exception-object)
                           (string= (py-exception-class-name v) "StopIteration"))
                  (return-from done (nreverse result)))))))
        (loop (push (py-next it) result))))))

;;;; ─────────────────────────────────────────────────────────────────────────
;;;; print
;;;; ─────────────────────────────────────────────────────────────────────────

(defbuiltin +builtin-print+ "print" (&rest args)
  (let* ((kwargs *current-kwargs*)
         (sep-pair (assoc "sep" kwargs :test #'string=))
         (end-pair (assoc "end" kwargs :test #'string=))
         (sep (if (and sep-pair (typep (cdr sep-pair) 'py-str))
                  (py-str-value (cdr sep-pair))
                  " "))
         (end (if (and end-pair (typep (cdr end-pair) 'py-str))
                  (py-str-value (cdr end-pair))
                  (string #\Newline))))
    (format t "~{~A~}" (loop for (obj . rest) on (mapcar #'py-str-of args)
                              collect obj
                              when rest collect sep))
    (write-string end)
    +py-none+))

;;;; ─────────────────────────────────────────────────────────────────────────
;;;; repr / str
;;;; ─────────────────────────────────────────────────────────────────────────

(defbuiltin +builtin-repr+ "repr" (obj)
  (make-py-str (py-repr obj)))

(defbuiltin +builtin-str+ "str" (&rest args)
  (if (null args)
      (make-py-str "")
      (make-py-str (py-str-of (first args)))))

;;;; ─────────────────────────────────────────────────────────────────────────
;;;; int / float / bool / type
;;;; ─────────────────────────────────────────────────────────────────────────

(defbuiltin +builtin-int+ "int" (&rest args)
  (if (null args)
      (make-py-int 0)
      (let ((obj (first args))
            (base (or (second args)
                      (cdr (assoc "base" *current-kwargs* :test #'string=)))))
        (cond
          ((typep obj 'py-int)   obj)
          ((typep obj 'py-float) (make-py-int (truncate (py-float-value obj))))
          ((typep obj 'py-bool)  (make-py-int (if (py-bool-raw obj) 1 0)))
          ((typep obj 'py-str)
           (let ((s (string-trim '(#\Space #\Tab #\Newline #\Return) (py-str-value obj))))
             (handler-case
                 (make-py-int
                  (parse-integer s :radix (if base (py-int-value base) 10)))
               (error ()
                 (clython.runtime:py-raise "ValueError"
                   "invalid literal for int() with base ~A: ~S"
                   (if base (py-int-value base) 10) s)))))
          (t (clython.runtime:py-raise "TypeError" "int() argument must be a string, a bytes-like object or a real number, not '~A'"
                    (py-type-of obj)))))))

(defbuiltin +builtin-float+ "float" (&rest args)
  (if (null args)
      (make-py-float 0.0d0)
      (let ((obj (first args)))
        (cond
          ((typep obj 'py-float) obj)
          ((typep obj 'py-int)   (make-py-float (float (py-int-value obj) 1.0d0)))
          ((typep obj 'py-bool)  (make-py-float (if (py-bool-raw obj) 1.0d0 0.0d0)))
          ((typep obj 'py-str)
           (let ((s (string-trim '(#\Space #\Tab #\Newline) (py-str-value obj))))
             (cond
               ((string-equal s "nan")  (make-py-float (sb-kernel:make-double-float #x7FF80000 0)))
               ((string-equal s "inf")  (make-py-float sb-ext:double-float-positive-infinity))
               ((string-equal s "+inf") (make-py-float sb-ext:double-float-positive-infinity))
               ((string-equal s "-inf") (make-py-float sb-ext:double-float-negative-infinity))
               (t (make-py-float (float (read-from-string s) 1.0d0))))))
          (t (clython.runtime:py-raise "TypeError" "float() argument must be a string or a real number, not '~A'"
                    (py-type-of obj)))))))

(defbuiltin +builtin-complex+ "complex" (&rest args)
  (cond
    ((null args) (make-py-complex #C(0.0d0 0.0d0)))
    ((= (length args) 1)
     (let ((obj (first args)))
       (cond
         ((typep obj 'py-complex) obj)
         ((typep obj 'py-int)   (make-py-complex (complex (float (py-int-value obj) 1.0d0) 0.0d0)))
         ((typep obj 'py-float) (make-py-complex (complex (py-float-value obj) 0.0d0)))
         ((typep obj 'py-bool)  (make-py-complex (complex (if (py-bool-raw obj) 1.0d0 0.0d0) 0.0d0)))
         ((typep obj 'py-str)
          (let ((s (string-trim '(#\Space #\Tab #\Newline) (py-str-value obj))))
            ;; Simple parsing: handle "1+2j", "3j", "4", etc.
            ;; Delegate to CL reader after stripping j
            (handler-case
                (let ((val (read-from-string (substitute #\d #\j (substitute #\D #\J s)))))
                  (make-py-complex (coerce val '(complex double-float))))
              (error () (py-raise "ValueError" "complex() arg is a malformed string")))))
         (t (py-raise "TypeError" "complex() first argument must be a string or a number")))))
    ((= (length args) 2)
     (let ((real-val (let ((r (first args)))
                       (cond ((typep r 'py-int) (float (py-int-value r) 1.0d0))
                             ((typep r 'py-float) (py-float-value r))
                             ((typep r 'py-bool) (if (py-bool-raw r) 1.0d0 0.0d0))
                             (t (py-raise "TypeError" "complex() first argument must be a number")))))
           (imag-val (let ((i (second args)))
                       (cond ((typep i 'py-int) (float (py-int-value i) 1.0d0))
                             ((typep i 'py-float) (py-float-value i))
                             ((typep i 'py-bool) (if (py-bool-raw i) 1.0d0 0.0d0))
                             (t (py-raise "TypeError" "complex() second argument must be a number"))))))
       (make-py-complex (complex real-val imag-val))))
    (t (py-raise "TypeError" "complex() takes at most 2 arguments"))))

(defbuiltin +builtin-bool+ "bool" (&rest args)
  (if (null args)
      +py-false+
      (py-bool-from-cl (py-bool-val (first args)))))

(defvar *type-type* (make-py-type :name "type")
  "Canonical 'type' type object for type(type) is type.")

(defbuiltin +builtin-type+ "type" (&rest args)
  (cond
    ;; type(obj) — return the type
    ((= (length args) 1)
     (let* ((obj (first args))
            (cls (py-object-class obj)))
       (cond
         ;; User-defined class instances: return their class
         ((typep cls 'py-type) cls)
         ;; py-type objects: type(SomeClass) → type
         ((typep obj 'py-type)
          (or *type-type* (make-py-type :name "type")))
         ;; py-function representing a builtin type → type
         ((and (typep obj 'py-function)
               (member (py-function-name obj)
                       '("int" "str" "float" "bool" "list" "tuple" "dict"
                         "set" "frozenset" "bytes" "type" "object" "complex"
                         "range" "enumerate" "zip" "map" "filter" "reversed"
                         "super" "property" "staticmethod" "classmethod")
                       :test #'string=))
          (or *type-type* (make-py-type :name "type")))
         ;; Default
         (t (make-py-type :name (py-type-of obj))))))
    ;; type(name, bases, dict) — create a new class
    ((= (length args) 3)
     (let* ((name-obj (first args))
            (bases-obj (second args))
            (dict-obj (third args))
            (name (py-str-value name-obj))
            (bases (coerce (py-tuple-value bases-obj) 'list))
            (tdict (make-hash-table :test #'equal)))
       ;; Copy dict entries
       (maphash (lambda (k v)
                  (setf (gethash k tdict) v))
                (py-dict-value dict-obj))
       (make-py-type :name name :bases bases :tdict tdict)))
    (t (py-raise "TypeError" "type() takes 1 or 3 arguments"))))

;;;; ─────────────────────────────────────────────────────────────────────────
;;;; len
;;;; ─────────────────────────────────────────────────────────────────────────

(defbuiltin +builtin-len+ "len" (obj)
  (make-py-int (py-len obj)))

;;;; ─────────────────────────────────────────────────────────────────────────
;;;; isinstance / issubclass
;;;; ─────────────────────────────────────────────────────────────────────────

(defun %py-type-name->cl-class (name)
  "Map a Python type name to a CL class for isinstance checks."
  (cond
    ((string= name "NoneType")  'py-none)
    ((string= name "bool")      'py-bool)
    ((string= name "int")       'py-int)
    ((string= name "float")     'py-float)
    ((string= name "complex")   'py-complex)
    ((string= name "str")       'py-str)
    ((string= name "bytes")     'py-bytes)
    ((string= name "list")      'py-list)
    ((string= name "tuple")     'py-tuple)
    ((string= name "dict")      'py-dict)
    ((string= name "set")       'py-set)
    ((string= name "frozenset") 'py-frozenset)
    ((string= name "function")  'py-function)
    ((string= name "type")      'py-type)
    ((string= name "module")    'py-module)
    (t nil)))

(defun %is-subtype-p (cls target)
  "Check if CLS is TARGET or has TARGET as an ancestor in its bases."
  (when (typep cls 'py-type)
    (or (eq cls target)
        (some (lambda (base) (%is-subtype-p base target))
              (py-type-bases cls)))))

(defbuiltin +builtin-isinstance+ "isinstance" (obj typeobj)
  (py-bool-from-cl
   (let* ((name (cond
                  ((typep typeobj 'py-type) (py-type-name typeobj))
                  ((typep typeobj 'py-function) (py-function-name typeobj))
                  (t "")))
          (cl-class (%py-type-name->cl-class name)))
     (if cl-class
         (typep obj cl-class)
         ;; Check user-defined classes with full hierarchy walk
         (and (typep typeobj 'py-type)
              (let ((obj-cls (py-object-class obj)))
                (%is-subtype-p obj-cls typeobj)))))))

(defvar *builtin-type-hierarchy* (make-hash-table :test #'equal)
  "Maps builtin type name → list of parent type names (MRO-like).")

(defun %register-builtin-type-hierarchy ()
  (let ((tree '(("object"     . ())
                ("type"       . ("object"))
                ("int"        . ("object"))
                ("bool"       . ("int" "object"))
                ("float"      . ("object"))
                ("complex"    . ("object"))
                ("str"        . ("object"))
                ("bytes"      . ("object"))
                ("list"       . ("object"))
                ("tuple"      . ("object"))
                ("dict"       . ("object"))
                ("set"        . ("object"))
                ("frozenset"  . ("object"))
                ("NoneType"   . ("object"))
                ("function"   . ("object")))))
    (dolist (entry tree)
      (setf (gethash (car entry) *builtin-type-hierarchy*)
            (cons (car entry) (cdr entry))))))

(%register-builtin-type-hierarchy)

(defbuiltin +builtin-issubclass+ "issubclass" (subtype supertype)
  (py-bool-from-cl
   (let ((sub-name (cond
                     ((typep subtype 'py-type) (py-type-name subtype))
                     ((typep subtype 'py-function) (py-function-name subtype))
                     (t "")))
         (super-name (cond
                       ((typep supertype 'py-type) (py-type-name supertype))
                       ((typep supertype 'py-function) (py-function-name supertype))
                       (t ""))))
     (or (string= sub-name super-name)
         ;; Check user-defined class hierarchy
         (and (typep subtype 'py-type)
              (%is-subtype-p subtype supertype))
         ;; Check ABC virtual subclassing via _abc_registry
         (and (typep supertype 'py-type)
              (let ((reg (gethash "_abc_registry" (py-type-dict supertype))))
                (and reg (typep reg 'clython.runtime:py-list)
                     (some (lambda (r) (equal r subtype))
                           (coerce (clython.runtime:py-list-value reg) 'list)))))
         ;; Check __subclasshook__ on supertype (classmethod)
         (and (typep supertype 'py-type)
              (handler-case
                  (multiple-value-bind (hook found)
                      (clython.runtime::%lookup-in-class-hierarchy supertype "__subclasshook__")
                    (when found
                      (let* ((fn (cond
                                   ((typep hook 'clython.runtime:py-classmethod-wrapper)
                                    (clython.runtime:py-classmethod-function hook))
                                   ((typep hook 'clython.runtime:py-method)
                                    (clython.runtime:py-method-function hook))
                                   (t hook)))
                             (result (clython.runtime:py-call fn supertype subtype)))
                        ;; NotImplemented (None in Clython) → fall through
                        (and (not (eq result clython.runtime:+py-none+))
                             (clython.runtime:py-bool-val result)))))
                (error () nil)))
         ;; Check built-in exception hierarchy
         (clython.runtime:exception-is-subclass-p sub-name super-name)
         ;; Check built-in type hierarchy
         (let ((mro (gethash sub-name *builtin-type-hierarchy*)))
           (when mro (member super-name mro :test #'string=)))))))

;;;; ─────────────────────────────────────────────────────────────────────────
;;;; range
;;;; ─────────────────────────────────────────────────────────────────────────

(defbuiltin +builtin-range+ "range" (&rest args)
  (cond
    ((= (length args) 1)
     (make-py-range 0 (py-int-value (first args)) 1))
    ((= (length args) 2)
     (make-py-range (py-int-value (first args))
                    (py-int-value (second args))
                    1))
    ((= (length args) 3)
     (make-py-range (py-int-value (first args))
                    (py-int-value (second args))
                    (py-int-value (third args))))
    (t (clython.runtime:py-raise "TypeError" "range expected 1-3 arguments, got ~D" (length args)))))

;;;; ─────────────────────────────────────────────────────────────────────────
;;;; list / tuple / dict / set
;;;; ─────────────────────────────────────────────────────────────────────────

(defbuiltin +builtin-list+ "list" (&rest args)
  (if (null args)
      (make-py-list)
      (make-py-list (collect-iter (first args)))))

(defbuiltin +builtin-tuple+ "tuple" (&rest args)
  (if (null args)
      (make-py-tuple)
      (make-py-tuple (collect-iter (first args)))))

(defbuiltin +builtin-dict+ "dict" (&rest args)
  (let ((result (make-py-dict)))
    ;; Handle positional arg: another dict or iterable of (key, val) pairs
    (when args
      (let ((src (first args)))
        (cond
          ((typep src 'py-dict)
           (maphash (lambda (k v)
                      (setf (gethash k (py-dict-value result)) v))
                    (py-dict-value src)))
          (t
           ;; iterable of 2-element iterables.
           ;; Route through py-setitem so keys are normalised the same way
           ;; dict literals and d[k]=v are. Storing into the hash table
           ;; directly only unwrapped py-str, so dict([(1,"a")]) produced a
           ;; key no lookup could ever match.
           (dolist (pair (collect-iter src))
             (let ((k (py-getitem pair (make-py-int 0)))
                   (v (py-getitem pair (make-py-int 1))))
               (py-setitem result k v)))))))
    ;; Merge keyword arguments (keys are already CL strings from the evaluator)
    (dolist (kw *current-kwargs*)
      (setf (gethash (car kw) (py-dict-value result)) (cdr kw)))
    result))

(defbuiltin +builtin-set+ "set" (&rest args)
  (if (null args)
      (make-py-set)
      (make-py-set (collect-iter (first args)))))

(defbuiltin +builtin-frozenset+ "frozenset" (&rest args)
  (if (null args)
      (make-py-frozenset)
      (make-py-frozenset (collect-iter (first args)))))

;;;; ─────────────────────────────────────────────────────────────────────────
;;;; abs / min / max / sum
;;;; ─────────────────────────────────────────────────────────────────────────

(defbuiltin +builtin-abs+ "abs" (obj)
  (py-abs obj))

(defbuiltin +builtin-round+ "round" (number &optional (ndigits nil ndigits-p))
  ;; round(x, ndigits=n) — accept the keyword form as well as positional.
  (let ((kw (cdr (assoc "ndigits" *current-kwargs* :test #'string=))))
    (when (and kw (not ndigits-p))
      (setf ndigits kw ndigits-p t)))
  (let ((val (cond
               ((typep number 'py-int) (py-int-value number))
               ((typep number 'py-float) (py-float-value number))
               ((typep number 'py-bool) (if (eq number +py-true+) 1 0))
               (t (py-raise "TypeError" "type ~A doesn't define __round__"
                            (py-type-name number))))))
    (if (or (not ndigits-p) (eq ndigits +py-none+))
        ;; round(x) or round(x, None) → int
        (make-py-int (round val))
        ;; round(x, n) → float (or int if input was int)
        (let ((n (cond
                   ((typep ndigits 'py-int) (py-int-value ndigits))
                   (t (py-raise "TypeError" "integer argument expected, got ~A"
                                (py-type-name ndigits))))))
          (let ((factor (expt 10.0d0 n)))
            (if (typep number 'py-int)
                (make-py-int (round val))
                (make-py-float (/ (fround (* val factor)) factor))))))))

(defbuiltin +builtin-min+ "min" (&rest args)
  (let ((items (if (and (= (length args) 1)
                        (not (typep (first args) 'py-int))
                        (not (typep (first args) 'py-float)))
                   (collect-iter (first args))
                   args))
        (default (cdr (assoc "default" *current-kwargs* :test #'string=)))
        (key-fn (cdr (assoc "key" *current-kwargs* :test #'string=))))
    ;; default= applies only to an empty sequence; with items present CPython
    ;; ignores it.
    (cond
      ((and (null items) default) default)
      ((null items)
       (clython.runtime:py-raise "ValueError" "min() arg is an empty sequence"))
      ;; key= compares f(a) against f(b) but still returns the original item.
      ;; CPython keeps the first item on ties, so compare strictly.
      (key-fn (reduce (lambda (a b)
                        (if (py-lt (py-call key-fn b) (py-call key-fn a)) b a))
                      items))
      (t (reduce (lambda (a b) (if (py-lt a b) a b)) items)))))

(defbuiltin +builtin-max+ "max" (&rest args)
  (let ((items (if (and (= (length args) 1)
                        (not (typep (first args) 'py-int))
                        (not (typep (first args) 'py-float)))
                   (collect-iter (first args))
                   args))
        (default (cdr (assoc "default" *current-kwargs* :test #'string=)))
        (key-fn (cdr (assoc "key" *current-kwargs* :test #'string=))))
    ;; default= applies only to an empty sequence; with items present CPython
    ;; ignores it.
    (cond
      ((and (null items) default) default)
      ((null items)
       (clython.runtime:py-raise "ValueError" "max() arg is an empty sequence"))
      ;; key= compares f(a) against f(b) but still returns the original item.
      ;; CPython keeps the first item on ties, so compare strictly.
      (key-fn (reduce (lambda (a b)
                        (if (py-gt (py-call key-fn b) (py-call key-fn a)) b a))
                      items))
      (t (reduce (lambda (a b) (if (py-gt a b) a b)) items)))))

(defbuiltin +builtin-divmod+ "divmod" (a b)
  ;; Check for user-defined __divmod__ first
  (let ((fn (%lookup-dunder a "__divmod__")))
    (if fn
        (py-call fn a b)
        ;; Fallback: integer / float divmod
        (let ((av (py->cl a))
              (bv (py->cl b)))
          (when (zerop bv) (py-raise "ZeroDivisionError" "integer division or modulo by zero"))
          (multiple-value-bind (q r) (floor av bv)
            (make-py-tuple (list (if (and (integerp q) (integerp av) (integerp bv))
                                     (make-py-int q)
                                     (make-py-float (coerce q 'double-float)))
                                 (if (and (integerp r) (integerp av) (integerp bv))
                                     (make-py-int r)
                                     (make-py-float (coerce r 'double-float))))))))))

(defbuiltin +builtin-pow+ "pow" (&rest args)
  (let ((base (first args))
        (exp  (second args))
        (mod  (third args)))
    (let ((result
            (cond
              ((and (typep base 'py-int) (typep exp 'py-int))
               (let ((bv (py-int-value base))
                     (ev (py-int-value exp)))
                 (if (< ev 0)
                     (make-py-float (expt (float bv 1.0d0) (float ev 1.0d0)))
                     (make-py-int (expt bv ev)))))
              (t (make-py-float
                  (expt (coerce (py->cl base) 'double-float)
                        (coerce (py->cl exp)  'double-float)))))))
      (if mod
          (let ((mv (py-int-value mod)))
            (make-py-int (mod (py-int-value result) mv)))
          result))))

(defbuiltin +builtin-sum+ "sum" (&rest args)
  (let ((iterable (first args))
        (start (if (second args) (second args) (make-py-int 0))))
    (reduce #'py-add (collect-iter iterable) :initial-value start)))

;;;; ─────────────────────────────────────────────────────────────────────────
;;;; id / hash / callable
;;;; ─────────────────────────────────────────────────────────────────────────

(defbuiltin +builtin-id+ "id" (obj)
  (make-py-int (py-id obj)))

(defbuiltin +builtin-hash+ "hash" (obj)
  (make-py-int (py-hash obj)))

(defbuiltin +builtin-callable+ "callable" (obj)
  (py-bool-from-cl (or (typep obj 'py-function)
                       (typep obj 'py-method)
                       (typep obj 'py-type))))

;;;; ─────────────────────────────────────────────────────────────────────────
;;;; iter / next
;;;; ─────────────────────────────────────────────────────────────────────────

(defbuiltin +builtin-iter+ "iter" (obj)
  (py-iter obj))

(defbuiltin +builtin-next+ "next" (&rest args)
  (let ((it (first args))
        (default (second args)))
    (handler-case
        (py-next it)
      (stop-iteration ()
        (if default
            default
            (py-raise "StopIteration" ""))))))

;;;; ─────────────────────────────────────────────────────────────────────────
;;;; chr / ord
;;;; ─────────────────────────────────────────────────────────────────────────

(defbuiltin +builtin-chr+ "chr" (obj)
  (make-py-str (string (code-char (py-int-value obj)))))

(defbuiltin +builtin-ord+ "ord" (obj)
  (let ((s (py-str-value obj)))
    (unless (= (length s) 1)
      (clython.runtime:py-raise "TypeError" "ord() expected a character, but string of length ~D found"
             (length s)))
    (make-py-int (char-code (char s 0)))))

;;;; ─────────────────────────────────────────────────────────────────────────
;;;; hex / oct / bin
;;;; ─────────────────────────────────────────────────────────────────────────

(defbuiltin +builtin-hex+ "hex" (obj)
  (make-py-str (format nil "0x~(~x~)" (py-int-value obj))))

(defbuiltin +builtin-oct+ "oct" (obj)
  (make-py-str (format nil "0o~o" (py-int-value obj))))

(defbuiltin +builtin-bin+ "bin" (obj)
  (make-py-str (format nil "0b~b" (py-int-value obj))))

;;;; ─────────────────────────────────────────────────────────────────────────
;;;; any / all
;;;; ─────────────────────────────────────────────────────────────────────────

(defbuiltin +builtin-any+ "any" (iterable)
  (py-bool-from-cl
   (some #'py-bool-val (collect-iter iterable))))

(defbuiltin +builtin-all+ "all" (iterable)
  (py-bool-from-cl
   (every #'py-bool-val (collect-iter iterable))))

;;;; ─────────────────────────────────────────────────────────────────────────
;;;; sorted / reversed
;;;; ─────────────────────────────────────────────────────────────────────────

(defbuiltin +builtin-sorted+ "sorted" (&rest args)
  (let* ((iterable (first args))
         (items (collect-iter iterable))
         (key-fn (or (cdr (assoc "key" *current-kwargs* :test #'string=))
                     (getf (rest args) :key nil)))
         (reverse-p (or (cdr (assoc "reverse" *current-kwargs* :test #'string=))
                        (getf (rest args) :reverse nil)))
         (sorted (sort (copy-list items)
                       (lambda (a b)
                         (if key-fn
                             (py-lt (py-call key-fn a) (py-call key-fn b))
                             (py-lt a b))))))
    (make-py-list (if (and reverse-p (py-bool-val reverse-p))
                      (nreverse sorted)
                      sorted))))

(defbuiltin +builtin-reversed+ "reversed" (obj)
  (let ((items (cond
                 ((typep obj 'py-list)
                  (reverse (coerce (py-list-value obj) 'list)))
                 ((typep obj 'py-tuple)
                  (reverse (coerce (py-tuple-value obj) 'list)))
                 (t (reverse (collect-iter obj))))))
    (make-py-iterator
     (let ((lst items))
       (lambda ()
         (if (null lst)
             (error 'stop-iteration)
             (pop lst)))))))

;;;; ─────────────────────────────────────────────────────────────────────────
;;;; enumerate / zip / map / filter
;;;; ─────────────────────────────────────────────────────────────────────────

(defbuiltin +builtin-enumerate+ "enumerate" (&rest args)
  (let* ((iterable (first args))
         (start-arg (or (second args)
                        (cdr (assoc "start" *current-kwargs* :test #'string=))))
         (start (if start-arg (py-int-value start-arg) 0))
         (it (py-iter iterable))
         (counter start))
    (make-py-iterator
     (lambda ()
       (let ((val (py-next it)))  ; may signal stop-iteration
         (prog1 (make-py-tuple (list (make-py-int counter) val))
           (incf counter)))))))

(defbuiltin +builtin-zip+ "zip" (&rest iterables)
  (let ((iters (mapcar #'py-iter iterables)))
    (make-py-iterator
     (lambda ()
       (handler-case
           (make-py-tuple (mapcar #'py-next iters))
         (stop-iteration () (error 'stop-iteration)))))))

(defbuiltin +builtin-map+ "map" (fn &rest iterables)
  (let ((iters (mapcar #'py-iter iterables)))
    (make-py-iterator
     (lambda ()
       (let ((args (handler-case (mapcar #'py-next iters)
                     (stop-iteration () (error 'stop-iteration)))))
         (apply #'py-call fn args))))))

(defbuiltin +builtin-filter+ "filter" (fn iterable)
  (let ((it (py-iter iterable)))
    (make-py-iterator
     (lambda ()
       (loop
         (let ((item (py-next it)))  ; may signal stop-iteration
           (when (py-bool-val (if (typep fn 'py-none)
                                  item
                                  (py-call fn item)))
             (return item))))))))

;;;; ─────────────────────────────────────────────────────────────────────────
;;;; input
;;;; ─────────────────────────────────────────────────────────────────────────

(defbuiltin +builtin-input+ "input" (&rest args)
  (when args
    (format t "~A" (py-str-of (first args)))
    (force-output))
  (let ((line (read-line *standard-input* nil "")))
    (make-py-str line)))

;;;; ─────────────────────────────────────────────────────────────────────────
;;;; getattr / setattr / hasattr / delattr
;;;; ─────────────────────────────────────────────────────────────────────────

(defbuiltin +builtin-getattr+ "getattr" (&rest args)
  (let ((obj     (first args))
        (name    (py-str-value (second args)))
        (default (third args)))
    (handler-case
        (py-getattr obj name)
      (error ()
        (if default
            default
            (clython.runtime:py-raise "AttributeError" "object has no attribute '~A'" name))))))

(defbuiltin +builtin-setattr+ "setattr" (obj name value)
  (py-setattr obj (py-str-value name) value)
  +py-none+)

(defbuiltin +builtin-hasattr+ "hasattr" (obj name)
  (py-bool-from-cl
   (handler-case
       (progn (py-getattr obj (py-str-value name)) t)
     (error () nil))))

(defbuiltin +builtin-delattr+ "delattr" (obj name)
  (py-delattr obj (py-str-value name))
  +py-none+)

(defbuiltin +builtin-vars+ "vars" (&rest args)
  ;; vars() with no args: return current local namespace (not yet supported)
  ;; vars(obj): return obj.__dict__ as a dict
  (if (null args)
      (py-raise "NotImplementedError" "vars() with no arguments not yet supported in Clython")
      (let* ((obj (first args))
             (d (cond
                  ((typep obj 'py-module)
                   (py-module-dict obj))
                  ((typep obj 'py-object)
                   (py-object-dict obj))
                  (t nil))))
        (if (and d (hash-table-p d))
            (make-py-dict d)
            (py-raise "TypeError" "vars() argument must have __dict__ attribute")))))

;;;; ─────────────────────────────────────────────────────────────────────────
;;;; dir
;;;; ─────────────────────────────────────────────────────────────────────────

(defun %collect-class-attrs (cls)
  "Collect all attribute names from CLS and its base classes."
  (let ((names nil))
    (when (typep cls 'py-type)
      ;; Walk the MRO
      (dolist (c (or (%compute-c3-mro cls) (list cls)))
        (when (and (typep c 'py-type) (py-type-dict c))
          (maphash (lambda (k v)
                     (declare (ignore v))
                     (push k names))
                   (py-type-dict c)))))
    names))

(defbuiltin +builtin-dir+ "dir" (&rest args)
  ;; dir() with no args: not yet supported
  (if (null args)
      (py-raise "NotImplementedError" "dir() with no arguments not yet supported in Clython")
      (let ((obj (first args)))
        ;; Check for __dir__ dunder method
        (let ((dir-fn (%lookup-dunder obj "__dir__")))
          (if dir-fn
              ;; Call __dir__ and return sorted list
              (let ((result (py-call dir-fn obj)))
                ;; result should be a list; sort it
                (let* ((items (cond
                                ((typep result 'py-list)
                                 (coerce (py-list-value result) 'list))
                                ((typep result 'py-tuple)
                                 (coerce (py-tuple-value result) 'list))
                                (t nil)))
                       (sorted (sort (copy-list items)
                                     (lambda (a b)
                                       (string< (py-str-value a) (py-str-value b))))))
                  (make-py-list (coerce sorted 'vector))))
              ;; Default: collect names from instance dict + class hierarchy
              (let ((names nil))
                ;; Instance dict
                ;; NOTE: py-module is a subclass of py-object, so it must be
                ;; tested FIRST — otherwise a module matches the py-object
                ;; branch and we read its (empty) instance dict instead of its
                ;; module dict, making dir(some_module) return [].
                (let ((d (cond
                           ((typep obj 'py-module) (py-module-dict obj))
                           ((typep obj 'py-object) (py-object-dict obj))
                           (t nil))))
                  (when (hash-table-p d)
                    (maphash (lambda (k v)
                               (declare (ignore v))
                               (push k names))
                             d)))
                ;; Class hierarchy attrs
                (let ((cls (when (typep obj 'py-object) (py-object-class obj))))
                  (when cls
                    (setf names (append names (%collect-class-attrs cls)))))
                ;; Deduplicate, sort
                (let* ((deduped (remove-duplicates names :test #'string=))
                       (sorted (sort deduped #'string<))
                       (py-strs (mapcar #'make-py-str sorted)))
                  (make-py-list (coerce py-strs 'vector))))))
        )))

;;;; ─────────────────────────────────────────────────────────────────────────
;;;; format
;;;; ─────────────────────────────────────────────────────────────────────────

;; __import__ is registered dynamically after imports package loads
;; (see register-import-builtin in imports.lisp)

(defbuiltin +builtin-format+ "format" (obj &rest args)
  (let ((spec (if args (py-str-value (first args)) "")))
    ;; Try __format__ dunder
    (let ((fn (%lookup-dunder obj "__format__")))
      (if fn
          (py-call fn obj (make-py-str spec))
          ;; Default: use str()
          (make-py-str (py-str-of obj))))))

;;; staticmethod / classmethod / property

(defbuiltin +builtin-staticmethod+ "staticmethod" (func)
  (make-instance 'py-staticmethod-wrapper :function func))

(defbuiltin +builtin-classmethod+ "classmethod" (func)
  (make-instance 'py-classmethod-wrapper :function func))

(defbuiltin +builtin-property+ "property" (&rest args)
  (make-instance 'py-property-wrapper
                 :fget (if (>= (length args) 1) (first args) nil)
                 :fset (if (>= (length args) 2) (second args) nil)))

;;;; ─────────────────────────────────────────────────────────────────────────
;;;; Global builtins table
;;;; ─────────────────────────────────────────────────────────────────────────

(defvar *builtins* (make-hash-table :test #'equal)
  "Maps Python builtin name strings to their py-function objects.")

(defun %register-builtins ()
  (let ((pairs
         (list (cons "print"        +builtin-print+)
               (cons "repr"         +builtin-repr+)
               (cons "str"          +builtin-str+)
               (cons "int"          +builtin-int+)
               (cons "float"        +builtin-float+)
               (cons "bool"         +builtin-bool+)
               (cons "type"         *type-type*)
               (cons "len"          +builtin-len+)
               (cons "isinstance"   +builtin-isinstance+)
               (cons "issubclass"   +builtin-issubclass+)
               (cons "range"        +builtin-range+)
               (cons "list"         +builtin-list+)
               (cons "tuple"        +builtin-tuple+)
               (cons "dict"         +builtin-dict+)
               (cons "set"          +builtin-set+)
               (cons "frozenset"    +builtin-frozenset+)
               (cons "abs"          +builtin-abs+)
               (cons "round"        +builtin-round+)
               (cons "min"          +builtin-min+)
               (cons "max"          +builtin-max+)
               (cons "sum"          +builtin-sum+)
               (cons "pow"          +builtin-pow+)
               (cons "divmod"       +builtin-divmod+)
               (cons "id"           +builtin-id+)
               (cons "hash"         +builtin-hash+)
               (cons "callable"     +builtin-callable+)
               (cons "iter"         +builtin-iter+)
               (cons "next"         +builtin-next+)
               (cons "chr"          +builtin-chr+)
               (cons "ord"          +builtin-ord+)
               (cons "hex"          +builtin-hex+)
               (cons "oct"          +builtin-oct+)
               (cons "bin"          +builtin-bin+)
               (cons "any"          +builtin-any+)
               (cons "all"          +builtin-all+)
               (cons "sorted"       +builtin-sorted+)
               (cons "reversed"     +builtin-reversed+)
               (cons "enumerate"    +builtin-enumerate+)
               (cons "zip"          +builtin-zip+)
               (cons "map"          +builtin-map+)
               (cons "filter"       +builtin-filter+)
               (cons "input"        +builtin-input+)
               (cons "getattr"      +builtin-getattr+)
               (cons "setattr"      +builtin-setattr+)
               (cons "hasattr"      +builtin-hasattr+)
               (cons "delattr"      +builtin-delattr+)
               (cons "vars"         +builtin-vars+)
               (cons "dir"          +builtin-dir+)
               (cons "staticmethod" +builtin-staticmethod+)
               (cons "classmethod"  +builtin-classmethod+)
               (cons "property"     +builtin-property+)
               (cons "format"       +builtin-format+)
               (cons "complex"      +builtin-complex+)
               (cons "object"       (make-py-type :name "object"))
               ;; Constants
               (cons "Ellipsis"     clython.runtime:+py-ellipsis+)
               (cons "NotImplemented" clython.runtime:+py-none+)  ; stub for now
               )))
    (dolist (pair pairs)
      (setf (gethash (car pair) *builtins*) (cdr pair)))))

(%register-builtins)

;; Cache object type for MRO computation
(setf clython.runtime:*object-type*
      (gethash "object" *builtins*))

;; Populate object type dict with built-in methods.
;; object.__setattr__ does a raw write to instance dict, bypassing user __setattr__.
;; object.__getattribute__ does a raw read from instance dict.
(let ((obj-type (gethash "object" *builtins*))
      (raw-setattr (clython.runtime:make-py-function
                    :name "__setattr__"
                    :params '(self name value)
                    :cl-fn (lambda (self name value)
                             (let ((sname (if (typep name 'clython.runtime:py-str)
                                             (clython.runtime:py-str-value name)
                                             (clython.runtime:py-str-value name))))
                               (unless (hash-table-p (clython.runtime:py-object-dict self))
                                 (setf (clython.runtime:py-object-dict self)
                                       (make-hash-table :test #'equal)))
                               (setf (gethash sname (clython.runtime:py-object-dict self)) value)
                               clython.runtime:+py-none+))))
      (raw-getattribute (clython.runtime:make-py-function
                         :name "__getattribute__"
                         :params '(self name)
                         :cl-fn (lambda (self name)
                                  (let ((sname (if (typep name 'clython.runtime:py-str)
                                                  (clython.runtime:py-str-value name)
                                                  (clython.runtime:py-str-value name))))
                                    (clython.runtime:py-getattr self sname))))))
  (unless (clython.runtime:py-type-dict obj-type)
    (setf (clython.runtime:py-type-dict obj-type) (make-hash-table :test #'equal)))
  (setf (gethash "__setattr__" (clython.runtime:py-type-dict obj-type)) raw-setattr)
  (setf (gethash "__getattribute__" (clython.runtime:py-type-dict obj-type)) raw-getattribute)
  ;; object.__new__ — allocate a fresh instance of the given class.
  ;; Acts as an implicit staticmethod: the first positional arg is the class.
  ;; When called via super().__new__(cls), the method self is prepended
  ;; automatically, so the lambda accepts (cls &rest args) and ignores extras.
  (setf (gethash "__new__" (clython.runtime:py-type-dict obj-type))
        (clython.runtime:make-py-function
         :name "__new__"
         :params '(cls)
         :cl-fn (lambda (cls &rest args)
                  (declare (ignore args))
                  (if (typep cls 'clython.runtime:py-type)
                      (make-instance 'clython.runtime:py-object
                                     :py-class cls
                                     :py-dict (make-hash-table :test #'equal))
                      clython.runtime:+py-none+))))
  ;; object.__init_subclass__ — no-op classmethod stub so super().__init_subclass__(**kwargs) works.
  ;; Python spec: "This method is called when a class is subclassed."
  ;; The base object implementation is a no-op.
  (let ((noop-fn (clython.runtime:make-py-function
                  :name "__init_subclass__"
                  :params '(cls)
                  :cl-fn (lambda (cls) (declare (ignore cls)) clython.runtime:+py-none+))))
    (setf (gethash "__init_subclass__"
                   (clython.runtime:py-type-dict obj-type))
          (make-instance 'clython.runtime:py-classmethod-wrapper
                         :function noop-fn))))

;; type.__new__(mcs, name, bases, dict) — creates a new type object.
;; This is what super().__new__(mcs, ...) resolves to in metaclass definitions.
(unless (clython.runtime:py-type-dict *type-type*)
  (setf (clython.runtime:py-type-dict *type-type*) (make-hash-table :test #'equal)))
(setf (gethash "__new__" (clython.runtime:py-type-dict *type-type*))
      (clython.runtime:make-py-function
       :name "__new__"
       :cl-fn (lambda (mcs &rest args)
                (declare (ignore mcs))
                (cond
                  ((= (length args) 3)
                   (let* ((name-obj  (first args))
                          (bases-obj (second args))
                          (dict-obj  (third args))
                          (name (cond
                                  ((typep name-obj 'clython.runtime:py-str)
                                   (clython.runtime:py-str-value name-obj))
                                  ((stringp name-obj) name-obj)
                                  (t "")))
                          (bases (cond
                                   ((typep bases-obj 'clython.runtime:py-tuple)
                                    (coerce (clython.runtime:py-tuple-value bases-obj) 'list))
                                   ((typep bases-obj 'clython.runtime:py-list)
                                    (coerce (clython.runtime:py-list-value bases-obj) 'list))
                                   (t nil)))
                          (tdict (make-hash-table :test #'equal)))
                     (cond
                       ((typep dict-obj 'clython.runtime:py-dict)
                        (maphash (lambda (k v)
                                   (let ((key (if (typep k 'clython.runtime:py-str)
                                                  (clython.runtime:py-str-value k)
                                                  k)))
                                     (setf (gethash key tdict) v)))
                                 (clython.runtime:py-dict-value dict-obj)))
                       ((hash-table-p dict-obj)
                        (maphash (lambda (k v) (setf (gethash k tdict) v)) dict-obj)))
                     (clython.runtime:make-py-type :name name :bases bases :tdict tdict)))
                  (t (clython.runtime:py-raise "TypeError"
                       "type.__new__ takes 4 arguments"))))))

;;;; ─────────────────────────────────────────────────────────────────────────
;;;; Exception classes — registered as callable py-type objects in *builtins*
;;;; ─────────────────────────────────────────────────────────────────────────

(defun %make-exception-type (name)
  "Create a callable py-function that acts as a Python exception class constructor.
   When called with args, it creates a py-exception-object instance."
  (make-py-function :name name
                    :cl-fn (lambda (&rest args)
                              (make-py-exception-object name args))))

(defun %register-exception-builtins ()
  "Register all Python built-in exception names in *builtins*."
  (dolist (name '("BaseException"
                  "Exception"
                  "ArithmeticError"
                  "ZeroDivisionError"
                  "OverflowError"
                  "FloatingPointError"
                  "AssertionError"
                  "AttributeError"
                  "EOFError"
                  "ImportError"
                  "ModuleNotFoundError"
                  "LookupError"
                  "IndexError"
                  "KeyError"
                  "NameError"
                  "UnboundLocalError"
                  "OSError"
                  "FileNotFoundError"
                  "PermissionError"
                  "FileExistsError"
                  "IsADirectoryError"
                  "NotADirectoryError"
                  "RuntimeError"
                  "RecursionError"
                  "NotImplementedError"
                  "StopIteration"
                  "StopAsyncIteration"
                  "SyntaxError"
                  "IndentationError"
                  "TabError"
                  "TypeError"
                  "ValueError"
                  "UnicodeError"
                  "KeyboardInterrupt"
                  "SystemExit"
                  "GeneratorExit"))
    (setf (gethash name *builtins*) (%make-exception-type name))))

(%register-exception-builtins)


