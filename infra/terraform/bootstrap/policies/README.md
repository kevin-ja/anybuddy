# Permisos que necesita quien levanta anybuddy

`iac-anybuddy.json` es todo lo que Terraform y `setup/` pueden hacer en tu cuenta de AWS. Vive en el repo para que
cualquiera que lo clone sepa qué permisos dar, sin depender de una política que solo existe en la consola de otra
cuenta.

Tiene dos marcadores, `ACCOUNT_ID` y `REGION`, porque cada quien lo levanta en su propia cuenta. El setup genera la
versión con tus datos ya puestos en `setup/logs/aws-policies/iac-anybuddy.json`.

## Instalarla (una vez por cuenta, con un usuario admin)

1. **IAM → Policies → Create policy → JSON**: pegar la versión con tus datos y llamarla `iac-anybuddy`.
2. **IAM Identity Center → Permission sets → Create → Custom**: llamarlo `AnybuddyIaC` y agregarle, en *Customer
   managed policies*, el nombre `iac-anybuddy`.
3. **IAM Identity Center → AWS accounts → tu cuenta → Assign users or groups**: tu usuario con `AnybuddyIaC`.

AWS crea solo el rol (`AWSReservedSSO_AnybuddyIaC_…`) al asignarlo. Si la política cambia en el repo, se actualiza en
**IAM → iac-anybuddy → Edit → JSON**.

## Qué permite y por qué así

- **Solo lo que se llama `anybuddy-*`**: los buckets, los repos de ECR, los roles y el instance profile. La cuenta
  puede tener otros proyectos y esta política no los toca.
- **El bucket del estado no se puede borrar**, ni siquiera por error: perderlo es perder la memoria de Terraform.
- **Los roles solo pueden recibir las dos políticas de AWS que usa el EC2.** Sin ese límite, quien tenga estos permisos
  podría pegarle `AdministratorAccess` a un rol propio y saltarse todo lo demás.
- **EC2 se acota distinto**: AWS no deja filtrar redes ni máquinas por nombre. Crear se permite solo en tu región, y
  cambiar o borrar solo lo que tiene la etiqueta `Project = anybuddy`, que Terraform pone en todo lo que crea.
- **SSM**: correr comandos solo en el EC2 con la etiqueta `Role = anybuddy-app`. Es como `setup/` revisa y prueba el
  servicio, porque la api no está expuesta a internet.
