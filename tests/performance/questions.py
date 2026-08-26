"""
Preguntas que lanzan los usuarios virtuales.

Por que hay tres pools y no una lista suelta: la latencia de /chat depende de
que herramienta elija el agente, y la diferencia es enorme. Una pregunta de
reglamento dispara embedding + Chroma + reranker; una de link o de fecha lee un
JSON local en 1 ms. Medido en vacio: ~300 ms de tools contra ~1 ms.

Si el test mandara siempre lo mismo el resultado no valdria: todo reglamento
mide el peor caso y hace parecer que la infra no aguanta, todo link no mide
nada. El reparto real se fija con los pesos de las @task del locustfile
(80 / 10 / 10), no aqui.

Las preguntas estan en ingles porque el system prompt del agente contesta en
ingles y el faqs.txt esta en ingles. Y son muchas y variadas a proposito: el
mismo texto repetido mil veces no reproduce el trabajo real de recuperacion.
"""

# Reglamento -> search_academy_faqs (embedding + Chroma + reranker). El caro.
FAQ_QUESTIONS = [
    "What happens if I fail a sprint?",
    "How does the grading system work?",
    "Are pair programming sessions mandatory?",
    "What is pair programming and what is it for?",
    "What if my squad mates never show up to pair programming?",
    "Can I switch to another squad?",
    "Are sprint projects submitted individually or as a group?",
    "How long does each sprint last?",
    "When is the final project assigned?",
    "What is the difference between a sprint project and the final project?",
    "Are there classes during the final project?",
    "Who forms the final project groups?",
    "How are the final project teams put together?",
    "How are final projects assigned to students?",
    "Can I propose my own final project idea?",
    "Does the final project have TODOs like the sprint projects?",
    "Will I get a mentor during the final project?",
    "How many mentoring sessions are there per week?",
    "Is the final project graded individually or as a team?",
    "What exactly is evaluated in the final project?",
    "Who grades the final project?",
    "What is taught in the English classes?",
    "Do the English classes cover grammar?",
    "Are the optional sections of the sprint projects reviewed?",
    "Do all sprint projects have an optional part?",
    "What operating system do you recommend for the program?",
    "Which IDE should I use?",
    "What are the rules about working together on a sprint project?",
    "I am worried about falling behind, what happens then?",
    "How much time per week should I expect to dedicate?",
]

# Links -> get_class_link. Solo lee un JSON.
LINK_QUESTIONS = [
    "Can you give me the link for the theory classes?",
    "Where do I join the practical classes?",
    "Send me the Notion dashboard link please",
    "What is the zoom link for Alfredo's class?",
    "I need the link to the recordings of the theory sessions",
    "Where is the platform dashboard?",
    "Link for live classes?",
    "Where do the lab sessions happen?",
]

# Fechas -> get_sprint_deadline. Solo lee un JSON.
DEADLINE_QUESTIONS = [
    "When is sprint 1 due?",
    "What is the deadline for sprint 2?",
    "When do I have to submit sprint 3?",
    "Give me the due date for sprint 4",
    "Is sprint 2 due this week?",
    "What day does sprint 3 close?",
    "Deadline for the first sprint project?",
    "When does sprint 4 end?",
]
