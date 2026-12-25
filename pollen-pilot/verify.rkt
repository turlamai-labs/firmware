#lang racket/base
(require racket/file racket/list racket/path racket/string folio/publication)
(provide verify-book)

;; Folio checks the grouped directory and the reader shell; the book checks
;; its own shape: every chapter opens with a numbered title and a summary in
;; a blockquote.
(define (verify-book root entries)
  (define sources (filter (lambda (p) (regexp-match? #rx"[.]md$" (path->string p))) (directory-list "chapters")))
  (check (= (length entries) (length sources)) "Chapter count mismatch")
  (define outline (call-with-input-file "pollen-pilot/directory.rktd" read))
  (check (= 47 (length entries)) "Expected 47 content pages")
  (check (= 8 (length outline)) "Expected prologue, six parts and appendices")
  (for ([entry (in-list entries)])
    (define source (hash-ref entry 'source))
    (define lines (file->lines source))
    (check (and (pair? lines) (regexp-match? #px"^# (第 [0-9]+ 章|序章|附录 [ABC]) " (first lines)))
           "Missing chapter title: ~a" source)
    (check (and (>= (length lines) 3) (string-prefix? (third lines) "> "))
           "Missing chapter summary: ~a" source))
  (displayln "Verified 47 chapters and the chapter openings."))
